package control

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// Sign-up codes are 12 characters from an alphabet without look-alikes
// (no 0/O, 1/I/L, 5/S, 2/Z), shown as XXXX-XXXX-XXXX: about 56 bits, read
// out over the phone without mistakes.
const (
	codeAlphabet = "346789ABCDEFGHJKMNPQRTUVWXY"
	codeLength   = 12
	// CodeTTL is how long a sign-up code works.
	CodeTTL = 7 * 24 * time.Hour
)

var (
	ErrBadCode     = errors.New("unknown sign-up code")
	ErrCodeUsed    = errors.New("sign-up code already used")
	ErrCodeExpired = errors.New("sign-up code expired")
)

// NewSignupCode returns a fresh code, its hash for storage and a hint (the
// last group) to tell codes apart in the console.
func NewSignupCode() (code, hash, hint string, err error) {
	var b strings.Builder
	max := big.NewInt(int64(len(codeAlphabet)))
	for i := 0; i < codeLength; i++ {
		if i > 0 && i%4 == 0 {
			b.WriteByte('-')
		}
		n, err := rand.Int(rand.Reader, max)
		if err != nil {
			return "", "", "", err
		}
		b.WriteByte(codeAlphabet[n.Int64()])
	}
	code = b.String()
	return code, HashToken(NormalizeCode(code)), code[len(code)-4:], nil
}

// NormalizeCode drops spaces and dashes and upper-cases, so "k7qm 4xpt-9hdw"
// matches "K7QM-4XPT-9HDW".
func NormalizeCode(s string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(s) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// SignupCode is the console's view of a shop's latest code; never the code.
type SignupCode struct {
	Hint      string     `json:"hint"`
	CreatedAt time.Time  `json:"created_at"`
	ExpiresAt time.Time  `json:"expires_at"`
	UsedAt    *time.Time `json:"used_at"`
}

// NewCode stores a code for an installation. Earlier unused codes stop working.
func (s *Store) NewCode(ctx context.Context, id uuid.UUID, hash, hint string, now time.Time) (time.Time, error) {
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
	if _, err := tx.Exec(ctx, `DELETE FROM signup_codes WHERE installation_id = $1 AND used_at IS NULL`, id); err != nil {
		return time.Time{}, err
	}
	expires := now.Add(CodeTTL)
	if _, err := tx.Exec(ctx, `
		INSERT INTO signup_codes (code_hash, installation_id, hint, created_at, expires_at) VALUES ($1, $2, $3, $4, $5)`,
		hash, id, hint, now, expires); err != nil {
		return time.Time{}, err
	}
	return expires, tx.Commit(ctx)
}

// LatestCode is the installation's newest sign-up code, if any.
func (s *Store) LatestCode(ctx context.Context, id uuid.UUID) (*SignupCode, error) {
	var c SignupCode
	err := s.pool.QueryRow(ctx, `
		SELECT hint, created_at, expires_at, used_at FROM signup_codes
		WHERE installation_id = $1 ORDER BY created_at DESC LIMIT 1`, id).Scan(&c.Hint, &c.CreatedAt, &c.ExpiresAt, &c.UsedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	return &c, err
}

// Activate trades a sign-up code for the installation's new token. The code
// is used up, any token the installation had stops working, and the shop
// counts as freshly set up (no copy warnings carried over).
func (s *Store) Activate(ctx context.Context, codeHash, tokenHash, from string, now time.Time) (uuid.UUID, string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return uuid.Nil, "", err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var id uuid.UUID
	var expires time.Time
	var used *time.Time
	err = tx.QueryRow(ctx, `SELECT installation_id, expires_at, used_at FROM signup_codes WHERE code_hash = $1 FOR UPDATE`,
		codeHash).Scan(&id, &expires, &used)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return uuid.Nil, "", ErrBadCode
	case err != nil:
		return uuid.Nil, "", err
	case used != nil:
		return uuid.Nil, "", ErrCodeUsed
	case !now.Before(expires):
		return uuid.Nil, "", ErrCodeExpired
	}
	if _, err := tx.Exec(ctx, `UPDATE signup_codes SET used_at = $2, used_from = $3 WHERE code_hash = $1`,
		codeHash, now, from); err != nil {
		return uuid.Nil, "", err
	}
	var name string
	if err := tx.QueryRow(ctx, `
		UPDATE installations
		SET token_hash = $2, activated_at = $3, activated_from = $4, started_at = NULL,
		    overlap_since = NULL, overlap_strikes = 0, clone_suspected_at = NULL
		WHERE id = $1 RETURNING name`, id, tokenHash, now, from).Scan(&name); err != nil {
		return uuid.Nil, "", err
	}
	return id, name, tx.Commit(ctx)
}

// DismissClone clears a copy warning the developer has dealt with.
func (s *Store) DismissClone(ctx context.Context, id uuid.UUID) error {
	return affected(s.pool.Exec(ctx, `
		UPDATE installations SET clone_suspected_at = NULL, overlap_since = NULL, overlap_strikes = 0 WHERE id = $1`, id))
}

// overlapStrikes is how many heartbeats from an older server process, within
// an hour, mark a shop as probably running on two servers. A restart can
// produce one (the old process's last heartbeat after the new one's first).
const overlapStrikes = 3

// Handlers -------------------------------------------------------------------

// NewCode is POST /installations/{id}/signup-code: a fresh code for setting
// the shop up, or moving it to a new computer. When it's used, the server
// that had the shop before is disconnected.
func (hd *Handler) NewCode(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	code, hash, hint, err := NewSignupCode()
	if err != nil {
		return err
	}
	expires, err := hd.store.NewCode(r.Context(), id, hash, hint, hd.now())
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"signup_code": code, "expires_at": expires, "hint": hint})
}

// DismissClone is POST /installations/{id}/dismiss-copy-warning.
func (hd *Handler) DismissClone(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	if err := hd.store.DismissClone(r.Context(), id); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("installation not found")
	} else if err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// Activate is POST /activate, called by a shop's server with the code the
// shop's owner typed in. It answers with everything the server needs to
// report in: its token, the key entitlements are signed with, and its first
// entitlement. Guessing is slowed down per address.
func (hd *Handler) Activate(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Code    string `json:"code"`
		Version string `json:"version"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	ip := clientIP(r)
	key := "activate:" + ip
	now := hd.now()
	if err := hd.limiter.check(key, now); err != nil {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many wrong codes. Wait 15 minutes and try again."}
	}
	code := NormalizeCode(in.Code)
	if len(code) != codeLength {
		hd.limiter.fail(key, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code",
			Message: "A sign-up code has 12 letters and numbers, like K7QM-4XPT-9HDW."}
	}
	token, tokenHash, err := NewInstallationToken()
	if err != nil {
		return err
	}
	id, name, err := hd.store.Activate(r.Context(), HashToken(code), tokenHash, ip, now)
	switch {
	case errors.Is(err, ErrBadCode):
		hd.limiter.fail(key, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code",
			Message: "That sign-up code isn't right. Check it, or ask Dukaflow for a new one."}
	case errors.Is(err, ErrCodeUsed):
		hd.limiter.fail(key, now)
		return &httpx.Error{Status: http.StatusConflict, Code: "code_used",
			Message: "That sign-up code has already been used. Ask Dukaflow for a new one."}
	case errors.Is(err, ErrCodeExpired):
		return &httpx.Error{Status: http.StatusGone, Code: "code_expired",
			Message: "That sign-up code has expired. Ask Dukaflow for a new one."}
	case err != nil:
		return err
	}
	hd.limiter.reset(key)
	sub, _, err := hd.store.Subscription(r.Context(), id)
	if err != nil {
		return err
	}
	signed, err := license.Sign(sub.Entitlement(id, name, hd.lic.Support, now), hd.lic.Key)
	if err != nil {
		return err
	}
	slog.Info("shop activated", "installation", name, "from", ip, "version", in.Version)
	deliver(hd.notifier, Alert{
		Title: name + " is set up", Priority: 3, Tags: "tada",
		Body: fmt.Sprintf("Its server used the sign-up code and is now reporting in (from %s).", ip),
	})
	return httpx.JSON(w, http.StatusOK, map[string]any{
		"installation_id": id, "name": name, "token": token,
		"public_key": PublicKey(hd.lic.Key), "support": hd.lic.Support, "entitlement": signed,
	})
}

func cloneAlert(name string) Alert {
	return Alert{
		Title: name + " may be running on two servers", Priority: 4, Tags: "warning",
		Body: "Two servers are reporting in with this shop's licence. If the shop hasn't just moved computers, " +
			"its copy may be shared. Give the shop a new sign-up code to disconnect the other server, or pause it.",
	}
}
