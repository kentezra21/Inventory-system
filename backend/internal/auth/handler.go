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
	joins      *joinLimiter
}

func NewHandler(store *Store, tokens *TokenService, refreshTTL time.Duration) *Handler {
	return &Handler{store: store, tokens: tokens, refreshTTL: refreshTTL, joins: newJoinLimiter()}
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
	u, err := h.store.UserByEmail(r.Context(), strings.TrimSpace(req.Email))
	if errors.Is(err, ErrNotFound) {
		return httpx.Unauthorized("invalid email or password")
	}
	if err != nil {
		return err
	}
	if !u.Active || !CheckPassword(u.PasswordHash, req.Password) {
		return httpx.Unauthorized("invalid email or password")
	}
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
