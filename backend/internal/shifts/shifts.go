// Package shifts tracks worker hours: staff clock in when they start and out
// when they leave, and managers see the hours each person worked.
package shifts

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Shift is one stretch of work, open until clocked out.
type Shift struct {
	ID        uuid.UUID  `json:"id"`
	UserID    uuid.UUID  `json:"user_id"`
	UserName  string     `json:"user_name"`
	StartedAt time.Time  `json:"started_at"`
	EndedAt   *time.Time `json:"ended_at"`
	// EndedBy names the manager who clocked the shift out, when it wasn't the
	// worker.
	EndedBy string `json:"ended_by"`
	// Seconds worked: up to now while the shift is open.
	Seconds float64 `json:"seconds"`
}

// Person is one person's hours in a period.
type Person struct {
	UserID  uuid.UUID `json:"user_id"`
	Name    string    `json:"name"`
	Role    string    `json:"role"`
	Seconds float64   `json:"seconds"`
	Shifts  int       `json:"shifts"`
	OnShift bool      `json:"on_shift"`
}

var (
	ErrAlreadyIn = errors.New("already clocked in")
	ErrNotIn     = errors.New("not clocked in")
)

type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// Hours of shifts are counted only inside the period asked for: a night
// shift across midnight counts towards both days.
const selectShift = `
	SELECT h.id, h.user_id, u.name, h.started_at, h.ended_at, COALESCE(e.name, ''),
	       extract(epoch FROM COALESCE(h.ended_at, $1::timestamptz) - h.started_at)::float8
	FROM shifts h JOIN users u ON u.id = h.user_id LEFT JOIN users e ON e.id = h.ended_by`

func scan(row pgx.Row) (Shift, error) {
	var s Shift
	err := row.Scan(&s.ID, &s.UserID, &s.UserName, &s.StartedAt, &s.EndedAt, &s.EndedBy, &s.Seconds)
	return s, err
}

// Current is the user's open shift, or nil.
func (s *Store) Current(ctx context.Context, user uuid.UUID, now time.Time) (*Shift, error) {
	sh, err := scan(s.pool.QueryRow(ctx, selectShift+` WHERE h.user_id = $2 AND h.ended_at IS NULL`, now, user))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	return &sh, err
}

func (s *Store) ClockIn(ctx context.Context, user uuid.UUID, now time.Time) (Shift, error) {
	var id uuid.UUID
	err := s.pool.QueryRow(ctx, `INSERT INTO shifts (user_id, started_at) VALUES ($1, $2) RETURNING id`, user, now).Scan(&id)
	if _, unique := db.IsUniqueViolation(err); unique {
		return Shift{}, ErrAlreadyIn
	}
	if err != nil {
		return Shift{}, err
	}
	return scan(s.pool.QueryRow(ctx, selectShift+` WHERE h.id = $2`, now, id))
}

// ClockOut ends the user's open shift.
func (s *Store) ClockOut(ctx context.Context, user uuid.UUID, now time.Time) (Shift, error) {
	var id uuid.UUID
	err := s.pool.QueryRow(ctx, `
		UPDATE shifts SET ended_at = GREATEST($2, started_at) WHERE user_id = $1 AND ended_at IS NULL RETURNING id`,
		user, now).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return Shift{}, ErrNotIn
	}
	if err != nil {
		return Shift{}, err
	}
	return scan(s.pool.QueryRow(ctx, selectShift+` WHERE h.id = $2`, now, id))
}

// End clocks out someone else's open shift (a manager closing a shift the
// worker forgot), at `at` (no later than now, no earlier than its start).
func (s *Store) End(ctx context.Context, id, by uuid.UUID, at, now time.Time) (Shift, error) {
	if at.After(now) {
		at = now
	}
	tag, err := s.pool.Exec(ctx, `
		UPDATE shifts SET ended_at = GREATEST($2, started_at), ended_by = $3 WHERE id = $1 AND ended_at IS NULL`,
		id, at, by)
	if err != nil {
		return Shift{}, err
	}
	if tag.RowsAffected() == 0 {
		return Shift{}, ErrNotIn
	}
	return scan(s.pool.QueryRow(ctx, selectShift+` WHERE h.id = $2`, now, id))
}

// Report is everyone's hours between from and to, and the shifts.
type Report struct {
	From   time.Time `json:"from"`
	To     time.Time `json:"to"`
	People []Person  `json:"people"`
	Shifts []Shift   `json:"shifts"`
}

func (s *Store) Report(ctx context.Context, from, to, now time.Time) (Report, error) {
	rep := Report{From: from, To: to, People: []Person{}, Shifts: []Shift{}}
	// The part of each shift inside [from, to), open shifts counted to now.
	rows, err := s.pool.Query(ctx, `
		SELECT u.id, u.name, u.role::text,
		       COALESCE(sum(extract(epoch FROM LEAST(COALESCE(h.ended_at, $3), $2) - GREATEST(h.started_at, $1))), 0)::float8,
		       count(h.id),
		       EXISTS (SELECT 1 FROM shifts o WHERE o.user_id = u.id AND o.ended_at IS NULL)
		FROM users u
		JOIN shifts h ON h.user_id = u.id AND h.started_at < $2 AND COALESCE(h.ended_at, $3) > $1
		GROUP BY u.id, u.name, u.role ORDER BY 4 DESC, u.name`, from, to, now)
	if err != nil {
		return rep, err
	}
	if rep.People, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (Person, error) {
		var p Person
		return p, row.Scan(&p.UserID, &p.Name, &p.Role, &p.Seconds, &p.Shifts, &p.OnShift)
	}); err != nil {
		return rep, err
	}
	if rep.People == nil {
		rep.People = []Person{}
	}
	rows, err = s.pool.Query(ctx, selectShift+`
		WHERE h.started_at < $3 AND COALESCE(h.ended_at, $1::timestamptz) > $2
		ORDER BY h.started_at DESC LIMIT 500`, now, from, to)
	if err != nil {
		return rep, err
	}
	rep.Shifts, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (Shift, error) { return scan(row) })
	if rep.Shifts == nil {
		rep.Shifts = []Shift{}
	}
	return rep, err
}

// Handlers -------------------------------------------------------------------

type Handler struct {
	store *Store
	now   func() time.Time
}

func NewHandler(store *Store) *Handler { return &Handler{store: store, now: time.Now} }

func principal(r *http.Request) (auth.Principal, error) {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return p, httpx.Unauthorized("not authenticated")
	}
	return p, nil
}

// Me is GET /shifts/me: the caller's open shift (null when clocked out).
func (h *Handler) Me(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	sh, err := h.store.Current(r.Context(), p.UserID, h.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"shift": sh})
}

// ClockIn is POST /shifts/clock-in.
func (h *Handler) ClockIn(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	sh, err := h.store.ClockIn(r.Context(), p.UserID, h.now())
	if errors.Is(err, ErrAlreadyIn) {
		return &httpx.Error{Status: http.StatusConflict, Code: "already_clocked_in", Message: "You're already clocked in."}
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, map[string]any{"shift": sh})
}

// ClockOut is POST /shifts/clock-out.
func (h *Handler) ClockOut(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	sh, err := h.store.ClockOut(r.Context(), p.UserID, h.now())
	if errors.Is(err, ErrNotIn) {
		return &httpx.Error{Status: http.StatusConflict, Code: "not_clocked_in", Message: "You aren't clocked in."}
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"shift": sh})
}

// End is POST /shifts/{id}/end (managers): {"at": RFC 3339, optional}.
func (h *Handler) End(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	var in struct {
		At *time.Time `json:"at"`
	}
	if r.ContentLength != 0 {
		if err := httpx.Decode(r, &in); err != nil {
			return err
		}
	}
	now := h.now()
	at := now
	if in.At != nil {
		at = *in.At
	}
	sh, err := h.store.End(r.Context(), id, p.UserID, at, now)
	if errors.Is(err, ErrNotIn) {
		return httpx.NotFound("no open shift with that id")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"shift": sh})
}

// Report is GET /shifts?from=&to= (managers): hours per person and the
// shifts. Defaults to the last 7 days.
func (h *Handler) Report(w http.ResponseWriter, r *http.Request) error {
	now := h.now()
	from, to := now.Add(-7*24*time.Hour), now
	for _, f := range []struct {
		name string
		dst  *time.Time
	}{{"from", &from}, {"to", &to}} {
		if raw := r.URL.Query().Get(f.name); raw != "" {
			t, err := time.Parse(time.RFC3339, raw)
			if err != nil {
				return httpx.BadRequest(f.name + " must be an RFC 3339 time")
			}
			*f.dst = t
		}
	}
	if !to.After(from) || to.Sub(from) > 400*24*time.Hour {
		return httpx.BadRequest("to must be after from, within a year")
	}
	rep, err := h.store.Report(r.Context(), from, to, now)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, rep)
}
