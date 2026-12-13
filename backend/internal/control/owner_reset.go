package control

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Owner password resets. Staff passwords are reset by a manager in the shop,
// but nobody in the shop can reset the owner's. The developer issues a
// one-time code for the shop (same format as sign-up codes) and sends it to
// the owner, who enters it with a new password on the sign-in screen. The
// shop's server has the code checked and used up here before it changes the
// password, so the code only works once, only for that shop, and only while
// the shop is connected.

// OwnerResetTTL is how long an owner reset code works.
const OwnerResetTTL = 24 * time.Hour

// NewOwnerReset stores a reset code for an installation. Earlier unused codes
// stop working.
func (s *Store) NewOwnerReset(ctx context.Context, id uuid.UUID, hash, hint string, now time.Time) (time.Time, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return time.Time{}, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var exists bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM installations WHERE id = $1)`, id).Scan(&exists); err != nil {
		return time.Time{}, err
	}
	if !exists {
		return time.Time{}, ErrNotFound
	}
	if _, err := tx.Exec(ctx, `DELETE FROM owner_reset_codes WHERE installation_id = $1 AND used_at IS NULL`, id); err != nil {
		return time.Time{}, err
	}
	expires := now.Add(OwnerResetTTL)
	if _, err := tx.Exec(ctx, `
		INSERT INTO owner_reset_codes (code_hash, installation_id, hint, created_at, expires_at) VALUES ($1, $2, $3, $4, $5)`,
		hash, id, hint, now, expires); err != nil {
		return time.Time{}, err
	}
	return expires, tx.Commit(ctx)
}

// RedeemOwnerReset uses up a reset code issued for installation id, and
// returns the shop's name. A code issued for another shop is unknown here.
func (s *Store) RedeemOwnerReset(ctx context.Context, id uuid.UUID, codeHash string, now time.Time) (string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var expires time.Time
	var used *time.Time
	err = tx.QueryRow(ctx, `
		SELECT expires_at, used_at FROM owner_reset_codes WHERE code_hash = $1 AND installation_id = $2 FOR UPDATE`,
		codeHash, id).Scan(&expires, &used)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return "", ErrBadCode
	case err != nil:
		return "", err
	case used != nil:
		return "", ErrCodeUsed
	case !now.Before(expires):
		return "", ErrCodeExpired
	}
	if _, err := tx.Exec(ctx, `UPDATE owner_reset_codes SET used_at = $2 WHERE code_hash = $1`, codeHash, now); err != nil {
		return "", err
	}
	var name string
	if err := tx.QueryRow(ctx, `SELECT name FROM installations WHERE id = $1`, id).Scan(&name); err != nil {
		return "", err
	}
	return name, tx.Commit(ctx)
}

// Handlers -------------------------------------------------------------------

// NewOwnerReset is POST /installations/{id}/owner-reset (developer): a
// one-time code, shown only now, that lets the shop's owner choose a new
// password on the sign-in screen within 24 hours.
func (hd *Handler) NewOwnerReset(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	code, hash, hint, err := NewSignupCode()
	if err != nil {
		return err
	}
	expires, err := hd.store.NewOwnerReset(r.Context(), id, hash, hint, hd.now())
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	}
	if err != nil {
		return err
	}
	slog.Info("owner reset code issued", "installation", id, "hint", hint)
	return httpx.JSON(w, http.StatusOK, map[string]any{"reset_code": code, "expires_at": expires, "hint": hint})
}

// RedeemOwnerReset is POST /control/v1/ingest/owner-reset {"code"}, called
// by a shop's server, with its token, when the owner enters a reset code. The
// messages are shown to the owner as they are. Wrong codes are slowed down
// per shop, and every reset alerts the developer.
func (hd *Handler) RedeemOwnerReset(w http.ResponseWriter, r *http.Request) error {
	token := bearer(r)
	if token == "" {
		return httpx.Unauthorized("installation token required")
	}
	id, err := hd.store.InstallationByToken(r.Context(), HashToken(token))
	if errors.Is(err, ErrUnknownToken) {
		return &httpx.Error{Status: http.StatusUnauthorized, Code: "unknown_installation",
			Message: "This server is no longer connected to NK Flow."}
	}
	if err != nil {
		return err
	}
	var in struct {
		Code string `json:"code"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	key, now := "owner-reset:"+id.String(), hd.now()
	if err := hd.limiter.check(key, now); err != nil {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many wrong reset codes. Wait 15 minutes and try again."}
	}
	invalid := &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code",
		Message: "That reset code isn’t right, or has been used. Ask NK Flow for a new one."}
	code := NormalizeCode(in.Code)
	if len(code) != codeLength {
		hd.limiter.fail(key, now)
		return invalid
	}
	name, err := hd.store.RedeemOwnerReset(r.Context(), id, HashToken(code), now)
	switch {
	case errors.Is(err, ErrBadCode), errors.Is(err, ErrCodeUsed):
		hd.limiter.fail(key, now)
		return invalid
	case errors.Is(err, ErrCodeExpired):
		return &httpx.Error{Status: http.StatusGone, Code: "code_expired",
			Message: "That reset code has expired. Ask NK Flow for a new one."}
	case err != nil:
		return err
	}
	hd.limiter.reset(key)
	slog.Info("owner reset code used", "installation", id, "shop", name)
	deliver(hd.notifier, Alert{Title: name + ": owner password reset", Priority: 3, Tags: "key",
		Body: "The owner chose a new password with the reset code you sent. If you didn't send one, check this shop."})
	w.WriteHeader(http.StatusNoContent)
	return nil
}
