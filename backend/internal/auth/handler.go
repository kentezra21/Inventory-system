package auth

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store      *Store
	tokens     *TokenService
	refreshTTL time.Duration
	joins      *attemptLimiter
	logins     *loginLimits
	// passwords counts wrong current passwords per account when changing it,
	// so a stolen session can't be used to guess the password.
	passwords *attemptLimiter
	// ownerResets counts failed owner resets per address.
	ownerResets *attemptLimiter
	// RedeemOwnerReset has NK Flow check and use up an owner reset code
	// (activation.Service.RedeemOwnerReset); nil on a server not connected
	// to NK Flow.
	RedeemOwnerReset func(ctx context.Context, code string) error
	// ScanLimit is how many scanning slots the plan allows (0: no limit).
	// Set by the server from the shop's license.
	ScanLimit func() int
}

func NewHandler(store *Store, tokens *TokenService, refreshTTL time.Duration) *Handler {
	return &Handler{store: store, tokens: tokens, refreshTTL: refreshTTL, joins: newAttemptLimiter(8), logins: newLoginLimits(),
		passwords: newAttemptLimiter(8), ownerResets: newAttemptLimiter(8)}
}

type tokenResponse struct {
	AccessToken  string    `json:"access_token"`
	RefreshToken string    `json:"refresh_token"`
	ExpiresAt    time.Time `json:"expires_at"`
	User         User      `json:"user"`
}

func (h *Handler) Login(w http.ResponseWriter, r *http.Request) error {
	var req struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		return err
	}
	ip, email, now := httpx.ClientIP(r), strings.ToLower(strings.TrimSpace(req.Email)), time.Now()
	if h.logins.blocked(ip, email, now) {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many failed sign-ins. Wait 15 minutes and try again."}
	}
	u, err := h.store.UserByEmail(r.Context(), strings.TrimSpace(req.Email))
	if errors.Is(err, ErrNotFound) {
		h.logins.fail(ip, email, now)
		return httpx.Unauthorized("invalid email or password")
	}
	if err != nil {
		return err
	}
	if !u.Active || !CheckPassword(u.PasswordHash, req.Password) {
		h.logins.fail(ip, email, now)
		return httpx.Unauthorized("invalid email or password")
	}
	h.logins.succeeded(ip, email)
	return h.issue(w, r, u)
}

func (h *Handler) Refresh(w http.ResponseWriter, r *http.Request) error {
	var req struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		return err
	}
	userID, err := h.store.ConsumeRefreshToken(r.Context(), HashRefreshToken(req.RefreshToken))
	if errors.Is(err, ErrNotFound) {
		return httpx.Unauthorized("refresh token is invalid or expired")
	}
	if err != nil {
		return err
	}
	u, err := h.store.UserByID(r.Context(), userID)
	if err != nil {
		return err
	}
	if !u.Active {
		return httpx.Unauthorized("account is disabled")
	}
	return h.issue(w, r, u)
}

func (h *Handler) Me(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	u, err := h.store.UserByID(r.Context(), p.UserID)
	if errors.Is(err, ErrNotFound) {
		return httpx.Unauthorized("user no longer exists")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, u)
}

// checkNewPassword is the rule for every password someone chooses: 8
// characters or more, and no more than bcrypt keeps (72 bytes).
func checkNewPassword(password string) error {
	switch {
	case len(password) < 8:
		return httpx.BadRequest("Choose a password of at least 8 characters.")
	case len(password) > 72:
		return httpx.BadRequest("Choose a password of at most 72 characters.")
	}
	return nil
}

// ChangePassword is POST /auth/password: {"current_password",
// "new_password"}, for whoever is signed in. Every other device they're
// signed in on is signed out; this one gets a new session in the reply.
// A wrong current password answers 400 wrong_password, not 401, which the
// apps take to mean the session ended.
func (h *Handler) ChangePassword(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	var in struct {
		CurrentPassword string `json:"current_password"`
		NewPassword     string `json:"new_password"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	key, now := p.UserID.String(), time.Now()
	if h.passwords.blocked(key, now) {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many wrong passwords. Wait 15 minutes and try again."}
	}
	if err := checkNewPassword(in.NewPassword); err != nil {
		return err
	}
	u, err := h.store.UserByID(r.Context(), p.UserID)
	if errors.Is(err, ErrNotFound) {
		return httpx.Unauthorized("user no longer exists")
	}
	if err != nil {
		return err
	}
	if !u.Active {
		return httpx.Unauthorized("account is disabled")
	}
	if !CheckPassword(u.PasswordHash, in.CurrentPassword) {
		h.passwords.fail(key, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "wrong_password",
			Message: "That isn’t your current password."}
	}
	if in.NewPassword == in.CurrentPassword {
		return httpx.BadRequest("Choose a password different from your current one.")
	}
	if err := h.store.SetPassword(r.Context(), u.ID, in.NewPassword); err != nil {
		return err
	}
	h.passwords.reset(key)
	slog.Info("password changed", "user", u.ID)
	return h.issue(w, r, u)
}

// OwnerReset is POST /auth/owner-reset: {"email", "code", "new_password"},
// for an owner (or admin) who forgot their password. The code comes from NK
// Flow, which checks and uses it up; then the password changes, every other
// device is signed out, and the owner is signed in here. Failures from one
// address are limited like sign-ins.
func (h *Handler) OwnerReset(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Email       string `json:"email"`
		Code        string `json:"code"`
		NewPassword string `json:"new_password"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	ip, now := httpx.ClientIP(r), time.Now()
	if h.ownerResets.blocked(ip, now) {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many failed attempts. Wait 15 minutes and try again."}
	}
	if err := checkNewPassword(in.NewPassword); err != nil {
		return err
	}
	if h.RedeemOwnerReset == nil {
		return &httpx.Error{Status: http.StatusConflict, Code: "not_connected",
			Message: "This shop isn’t connected to NK Flow, so a reset code can’t be checked."}
	}
	// The email is checked first, so a wrong one doesn't use up the code.
	u, err := h.store.UserByEmail(r.Context(), strings.TrimSpace(in.Email))
	if err != nil && !errors.Is(err, ErrNotFound) {
		return err
	}
	if err != nil || !u.Active || (u.Role != RoleOwner && u.Role != RoleAdmin) {
		h.ownerResets.fail(ip, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "not_owner",
			Message: "That email isn’t the owner’s account in this shop. Staff: ask your manager to reset your password."}
	}
	if err := h.RedeemOwnerReset(r.Context(), in.Code); err != nil {
		var apiErr *httpx.Error
		if errors.As(err, &apiErr) && apiErr.Code == "invalid_code" {
			h.ownerResets.fail(ip, now)
		}
		return err
	}
	if err := h.store.SetPassword(r.Context(), u.ID, in.NewPassword); err != nil {
		return err
	}
	h.ownerResets.reset(ip)
	slog.Info("owner password reset with a code from NK Flow", "user", u.ID)
	return h.issue(w, r, u)
}

// StreamToken issues a short-lived token for opening the event stream from a
// browser (see AuthenticateStream).
func (h *Handler) StreamToken(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	token, exp, err := h.tokens.IssueStream(p)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"token": token, "expires_at": exp})
}

func (h *Handler) issue(w http.ResponseWriter, r *http.Request, u User) error {
	access, exp, err := h.tokens.IssueAccess(u.ID, u.Role)
	if err != nil {
		return err
	}
	raw, hash, err := NewRefreshToken()
	if err != nil {
		return err
	}
	if err := h.store.SaveRefreshToken(r.Context(), u.ID, hash, time.Now().Add(h.refreshTTL)); err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, tokenResponse{
		AccessToken:  access,
		RefreshToken: raw,
		ExpiresAt:    exp,
		User:         u,
	})
}

// EnsureOwner creates the first owner account when the users table is empty.
// The owner is called name, or "Owner" when it's empty.
func EnsureOwner(ctx context.Context, store *Store, email, password, name string) error {
	n, err := store.CountUsers(ctx)
	if err != nil || n > 0 {
		return err
	}
	if email == "" || password == "" {
		slog.Warn("no users exist; set SEED_OWNER_EMAIL and SEED_OWNER_PASSWORD to create the first owner")
		return nil
	}
	if name = strings.TrimSpace(name); name == "" {
		name = "Owner"
	}
	if _, err := store.CreateUser(ctx, email, name, password, RoleOwner); err != nil {
		return err
	}
	slog.Info("created initial owner account", "email", email)
	return nil
}
