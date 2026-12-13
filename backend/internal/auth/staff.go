package auth

import (
	"context"
	"crypto/rand"
	"errors"
	"log/slog"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Employees join a shop with a code from a manager: 8 characters from an
// alphabet without look-alikes, shown as XXXX-XXXX. A code works once, for
// a week, and wrong guesses are slowed down per address.
const (
	joinAlphabet = "346789ABCDEFGHJKMNPQRTUVWXY"
	joinLength   = 8
	// JoinCodeTTL is how long a join code works.
	JoinCodeTTL = 7 * 24 * time.Hour
)

var (
	ErrBadJoinCode     = errors.New("unknown join code")
	ErrJoinCodeUsed    = errors.New("join code already used")
	ErrJoinCodeExpired = errors.New("join code expired")
	ErrEmailTaken      = errors.New("email already has an account")
	// ErrNotAllowed: the caller may not change this account.
	ErrNotAllowed = errors.New("not allowed")
	// ErrScanLimit: every scanning slot the plan allows is taken.
	ErrScanLimit = errors.New("scanning limit reached")
)

// NewJoinCode returns a fresh code, its hash for storage and a hint (the
// last group) to tell codes apart.
func NewJoinCode() (code, hash, hint string, err error) {
	var b strings.Builder
	max := big.NewInt(int64(len(joinAlphabet)))
	for i := 0; i < joinLength; i++ {
		if i > 0 && i%4 == 0 {
			b.WriteByte('-')
		}
		n, err := rand.Int(rand.Reader, max)
		if err != nil {
			return "", "", "", err
		}
		b.WriteByte(joinAlphabet[n.Int64()])
	}
	code = b.String()
	return code, HashRefreshToken(NormalizeJoinCode(code)), code[len(code)-4:], nil
}

// NormalizeJoinCode drops spaces and dashes and upper-cases, so "k7qm 4xpt"
// matches "K7QM-4XPT".
func NormalizeJoinCode(s string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(s) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// Invite is a join code waiting to be used; the code itself isn't kept.
// Role is the account it makes: cashier (an employee) or manager.
type Invite struct {
	ID              uuid.UUID `json:"id"`
	Hint            string    `json:"hint"`
	Role            Role      `json:"role"`
	InventoryAccess bool      `json:"inventory_access"`
	CreatedBy       string    `json:"created_by"`
	CreatedAt       time.Time `json:"created_at"`
	ExpiresAt       time.Time `json:"expires_at"`
}

func (s *Store) CreateInvite(ctx context.Context, hash, hint string, role Role, inventory bool, by uuid.UUID, now time.Time) (Invite, error) {
	if role == RoleManager {
		inventory = false // managers have the whole Inventory app anyway
	}
	inv := Invite{Hint: hint, Role: role, InventoryAccess: inventory, CreatedAt: now, ExpiresAt: now.Add(JoinCodeTTL)}
	err := s.pool.QueryRow(ctx, `
		INSERT INTO staff_invites (code_hash, hint, role, inventory_access, created_by, created_at, expires_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id`,
		hash, hint, role, inventory, by, now, inv.ExpiresAt).Scan(&inv.ID)
	return inv, err
}

// Invites lists the codes that can still be used.
func (s *Store) Invites(ctx context.Context, now time.Time) ([]Invite, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT i.id, i.hint, i.role, i.inventory_access, COALESCE(u.name, ''), i.created_at, i.expires_at
		FROM staff_invites i LEFT JOIN users u ON u.id = i.created_by
		WHERE i.used_at IS NULL AND i.expires_at > $1 ORDER BY i.created_at DESC`, now)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (Invite, error) {
		var i Invite
		err := row.Scan(&i.ID, &i.Hint, &i.Role, &i.InventoryAccess, &i.CreatedBy, &i.CreatedAt, &i.ExpiresAt)
		return i, err
	})
}

func (s *Store) DeleteInvite(ctx context.Context, id uuid.UUID) error {
	tag, err := s.pool.Exec(ctx, `DELETE FROM staff_invites WHERE id = $1 AND used_at IS NULL`, id)
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

// Join uses up a code and creates the account it was made for: an employee
// (cashier) or a manager.
func (s *Store) Join(ctx context.Context, codeHash, email, name, password string, now time.Time) (User, error) {
	hash, err := HashPassword(password)
	if err != nil {
		return User{}, err
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return User{}, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var id uuid.UUID
	var expires time.Time
	var used *time.Time
	var inventory bool
	var role Role
	err = tx.QueryRow(ctx, `
		SELECT id, expires_at, used_at, role, inventory_access FROM staff_invites WHERE code_hash = $1 FOR UPDATE`,
		codeHash).Scan(&id, &expires, &used, &role, &inventory)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return User{}, ErrBadJoinCode
	case err != nil:
		return User{}, err
	case used != nil:
		return User{}, ErrJoinCodeUsed
	case !now.Before(expires):
		return User{}, ErrJoinCodeExpired
	}
	u, err := scanUser(tx.QueryRow(ctx, `
		INSERT INTO users (email, name, password_hash, role, inventory_access) VALUES ($1, $2, $3, $4, $5)
		RETURNING `+userColumns, email, name, hash, role, inventory))
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return User{}, ErrEmailTaken
	}
	if err != nil {
		return User{}, err
	}
	if _, err := tx.Exec(ctx, `UPDATE staff_invites SET used_at = $2, used_by = $3 WHERE id = $1`, id, now, u.ID); err != nil {
		return User{}, err
	}
	return u, tx.Commit(ctx)
}

// Staff lists everyone with an account, managers first.
func (s *Store) Staff(ctx context.Context) ([]User, error) {
	rows, err := s.pool.Query(ctx, `SELECT `+userColumns+` FROM users
		ORDER BY CASE role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 WHEN 'manager' THEN 2 ELSE 3 END, lower(name)`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (User, error) { return scanUser(row) })
}

// CanManage is whether someone with role `by` may change (or invite) an
// account with role `target`: managers look after employees and stock
// clerks; the owner and admins also look after managers.
func CanManage(by, target Role) bool {
	switch target {
	case RoleCashier, RoleStockClerk:
		return by == RoleOwner || by == RoleAdmin || by == RoleManager
	case RoleManager:
		return by == RoleOwner || by == RoleAdmin
	}
	return false
}

// UpdateEmployee changes an employee's inventory access or whether they may
// scan, or disables (or enables) an employee, stock clerk or manager, as `by`
// is allowed to. A disabled account is signed out everywhere. Turning
// scanning on needs a free slot: scanLimit is the plan's number of scanning
// slots (0 for no limit), shared by registered devices and scanning staff.
func (s *Store) UpdateEmployee(ctx context.Context, by Role, id uuid.UUID, inventory, active, canScan *bool, scanLimit int) (User, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return User{}, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var target Role
	var scans bool
	err = tx.QueryRow(ctx, `SELECT role, can_scan FROM users WHERE id = $1 FOR UPDATE`, id).Scan(&target, &scans)
	if errors.Is(err, pgx.ErrNoRows) {
		return User{}, ErrNotFound
	}
	if err != nil {
		return User{}, err
	}
	if !CanManage(by, target) {
		return User{}, ErrNotAllowed
	}
	if target != RoleCashier {
		inventory = nil // only employees' Inventory access is switched
	}
	if canScan != nil && *canScan && !scans && scanLimit > 0 {
		// Same lock the device claim takes, so two people can't take the last slot.
		if _, err := tx.Exec(ctx, `LOCK TABLE capture_devices IN SHARE ROW EXCLUSIVE MODE`); err != nil {
			return User{}, err
		}
		var used int
		if err := tx.QueryRow(ctx, `
			SELECT (SELECT count(*) FROM capture_devices) + (SELECT count(*) FROM users WHERE can_scan AND active)`).
			Scan(&used); err != nil {
			return User{}, err
		}
		if used >= scanLimit {
			return User{}, ErrScanLimit
		}
	}
	u, err := scanUser(tx.QueryRow(ctx, `
		UPDATE users SET inventory_access = COALESCE($2, inventory_access), active = COALESCE($3, active),
			can_scan = COALESCE($4, can_scan)
		WHERE id = $1 RETURNING `+userColumns, id, inventory, active, canScan))
	if err != nil {
		return User{}, err
	}
	if !u.Active {
		if _, err := tx.Exec(ctx, `UPDATE refresh_tokens SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL`,
			id); err != nil {
			return User{}, err
		}
	}
	return u, tx.Commit(ctx)
}

// ResetPassword gives someone a new password, as `by` is allowed to (see
// CanManage), and signs them out everywhere. It doesn't enable a disabled
// account.
func (s *Store) ResetPassword(ctx context.Context, by Role, id uuid.UUID, password string) error {
	hash, err := HashPassword(password)
	if err != nil {
		return err
	}
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var target Role
	err = tx.QueryRow(ctx, `SELECT role FROM users WHERE id = $1 FOR UPDATE`, id).Scan(&target)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if !CanManage(by, target) {
		return ErrNotAllowed
	}
	if err := setPassword(ctx, tx, id, hash); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// HasStockAccess is whether a user may enter stock: managers and stock
// clerks always, an employee (cashier) only when a manager has allowed it.
func (s *Store) HasStockAccess(ctx context.Context, p Principal) (bool, error) {
	if p.Role != RoleCashier {
		return true, nil
	}
	var ok bool
	err := s.pool.QueryRow(ctx, `SELECT inventory_access AND active FROM users WHERE id = $1`, p.UserID).Scan(&ok)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return ok, err
}

// RequireStockAccess lets an employee enter stock only with Inventory access.
// It must run after Authenticate.
func RequireStockAccess(s *Store) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			p, _ := PrincipalFrom(r.Context())
			ok, err := s.HasStockAccess(r.Context(), p)
			if err != nil {
				httpx.WriteError(w, r, err)
				return
			}
			if !ok {
				httpx.WriteError(w, r, &httpx.Error{Status: http.StatusForbidden, Code: "no_inventory_access",
					Message: "Your account is for the till. Ask a manager to give you Inventory access."})
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// Handlers -------------------------------------------------------------------

// attemptLimiter slows guessing (join codes, passwords): after `limit`
// failures for one key in `window`, further attempts are refused until the
// window passes.
type attemptLimiter struct {
	mu     sync.Mutex
	fails  map[string][]time.Time
	limit  int
	window time.Duration
}

// limiterKeys is how many keys a limiter holds before it drops the expired
// ones, so guesses at many made-up emails can't grow it without end.
const limiterKeys = 10_000

func newAttemptLimiter(limit int) *attemptLimiter {
	return &attemptLimiter{fails: map[string][]time.Time{}, limit: limit, window: 15 * time.Minute}
}

func (l *attemptLimiter) blocked(key string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	recent := l.fails[key][:0]
	for _, t := range l.fails[key] {
		if now.Sub(t) < l.window {
			recent = append(recent, t)
		}
	}
	l.fails[key] = recent
	if len(recent) == 0 {
		delete(l.fails, key)
	}
	return len(recent) >= l.limit
}

// loginLimits slows password guessing, per 15 minutes: 8 failures for one
// account from one address (a cashier mistyping locks only themself, not the
// shop's other tills behind the same internet connection), 30 for one
// account from anywhere (guessing from many addresses), and 60 from one
// address (trying many accounts).
type loginLimits struct {
	pair, account, address *attemptLimiter
}

func newLoginLimits() *loginLimits {
	return &loginLimits{pair: newAttemptLimiter(8), account: newAttemptLimiter(30), address: newAttemptLimiter(60)}
}

func (l *loginLimits) blocked(ip, email string, now time.Time) bool {
	return l.pair.blocked(ip+" "+email, now) || l.account.blocked(email, now) || l.address.blocked(ip, now)
}

func (l *loginLimits) fail(ip, email string, now time.Time) {
	l.pair.fail(ip+" "+email, now)
	l.account.fail(email, now)
	l.address.fail(ip, now)
}

// succeeded forgives this person's own typos. The account and address
// counts are left to expire: signing in once shouldn't wipe out a guesser's
// tally.
func (l *loginLimits) succeeded(ip, email string) { l.pair.reset(ip + " " + email) }

func (l *attemptLimiter) fail(key string, now time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if len(l.fails) >= limiterKeys {
		for k, times := range l.fails {
			if len(times) == 0 || now.Sub(times[len(times)-1]) >= l.window {
				delete(l.fails, k)
			}
		}
	}
	l.fails[key] = append(l.fails[key], now)
}

func (l *attemptLimiter) reset(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.fails, key)
}

// Join is POST /auth/join: an employee creates their account with a join
// code from a manager, and is signed in.
func (h *Handler) Join(w http.ResponseWriter, r *http.Request) error {
	var in struct {
		Code     string `json:"code"`
		Name     string `json:"name"`
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	key, now := httpx.ClientIP(r), time.Now()
	if h.joins.blocked(key, now) {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited",
			Message: "Too many wrong codes. Wait 15 minutes and try again."}
	}
	in.Name, in.Email = strings.TrimSpace(in.Name), strings.TrimSpace(in.Email)
	switch {
	case in.Name == "":
		return httpx.BadRequest("Enter your name.")
	case !strings.Contains(in.Email, "@") || strings.ContainsAny(in.Email, " \t"):
		return httpx.BadRequest("Enter a valid email address.")
	}
	if err := checkNewPassword(in.Password); err != nil {
		return err
	}
	code := NormalizeJoinCode(in.Code)
	if len(code) != joinLength {
		h.joins.fail(key, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code",
			Message: "A join code has 8 letters and numbers, like K7QM-4XPT."}
	}
	u, err := h.store.Join(r.Context(), HashRefreshToken(code), in.Email, in.Name, in.Password, now)
	switch {
	case errors.Is(err, ErrBadJoinCode), errors.Is(err, ErrJoinCodeUsed):
		h.joins.fail(key, now)
		return &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code",
			Message: "That join code isn’t right, or has been used. Ask your manager for a new one."}
	case errors.Is(err, ErrJoinCodeExpired):
		return &httpx.Error{Status: http.StatusGone, Code: "code_expired",
			Message: "That join code has expired. Ask your manager for a new one."}
	case errors.Is(err, ErrEmailTaken):
		return httpx.Conflict("That email already has an account. Sign in instead.")
	case err != nil:
		return err
	}
	h.joins.reset(key)
	slog.Info("staff joined", "user", u.ID, "role", u.Role, "inventory_access", u.InventoryAccess)
	return h.issue(w, r, u)
}

// Staff is GET /staff (managers): everyone's accounts and the open join codes.
func (h *Handler) Staff(w http.ResponseWriter, r *http.Request) error {
	staff, err := h.store.Staff(r.Context())
	if err != nil {
		return err
	}
	invites, err := h.store.Invites(r.Context(), time.Now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"staff": staff, "invites": invites})
}

// CreateInvite is POST /staff/invites (managers): {"role": "cashier" |
// "manager", "inventory_access": bool}. Only the owner and admins make codes
// for managers. The code is shown this once.
func (h *Handler) CreateInvite(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	var in struct {
		Role            Role `json:"role"`
		InventoryAccess bool `json:"inventory_access"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if in.Role == "" {
		in.Role = RoleCashier
	}
	if in.Role != RoleCashier && in.Role != RoleManager {
		return httpx.BadRequest("role must be cashier or manager")
	}
	if !CanManage(p.Role, in.Role) {
		return httpx.Forbidden("Only the owner can add managers.")
	}
	code, hash, hint, err := NewJoinCode()
	if err != nil {
		return err
	}
	inv, err := h.store.CreateInvite(r.Context(), hash, hint, in.Role, in.InventoryAccess, p.UserID, time.Now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, map[string]any{"code": code, "invite": inv})
}

// DeleteInvite is DELETE /staff/invites/{id} (managers).
func (h *Handler) DeleteInvite(w http.ResponseWriter, r *http.Request) error {
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	if err := h.store.DeleteInvite(r.Context(), id); errors.Is(err, ErrNotFound) {
		return httpx.NotFound("join code not found")
	} else if err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// UpdateStaff is PATCH /staff/{id} (managers): {"inventory_access": bool,
// "active": bool, "can_scan": bool}, any of them. Managers change employees and stock
// clerks; the owner and admins also disable or enable managers.
func (h *Handler) UpdateStaff(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	var in struct {
		InventoryAccess *bool `json:"inventory_access"`
		Active          *bool `json:"active"`
		CanScan         *bool `json:"can_scan"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if id == p.UserID {
		return httpx.BadRequest("You can’t change your own account here.")
	}
	limit := 0
	if h.ScanLimit != nil {
		limit = h.ScanLimit()
	}
	u, err := h.store.UpdateEmployee(r.Context(), p.Role, id, in.InventoryAccess, in.Active, in.CanScan, limit)
	if errors.Is(err, ErrScanLimit) {
		return &httpx.Error{Status: http.StatusConflict, Code: "device_limit",
			Message: "All scanning slots are in use. Turn scanning off for someone else, remove a device, or upgrade to add more."}
	}
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("no one with that id")
	}
	if errors.Is(err, ErrNotAllowed) {
		return httpx.Forbidden("Only the owner can change a manager’s account.")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, u)
}

// ResetStaffPassword is POST /staff/{id}/password (managers):
// {"new_password"}, for someone who forgot theirs. Managers reset employees'
// and stock clerks' passwords; the owner and admins also managers'. The
// person is signed out everywhere and signs in with the new password.
func (h *Handler) ResetStaffPassword(w http.ResponseWriter, r *http.Request) error {
	p, _ := PrincipalFrom(r.Context())
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	var in struct {
		NewPassword string `json:"new_password"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if id == p.UserID {
		return httpx.BadRequest("Change your own password from your account menu.")
	}
	if err := checkNewPassword(in.NewPassword); err != nil {
		return err
	}
	err = h.store.ResetPassword(r.Context(), p.Role, id, in.NewPassword)
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("no one with that id")
	}
	if errors.Is(err, ErrNotAllowed) {
		return httpx.Forbidden("Only the owner can reset a manager’s password.")
	}
	if err != nil {
		return err
	}
	slog.Info("password reset", "user", id, "by", p.UserID)
	w.WriteHeader(http.StatusNoContent)
	return nil
}
