package inventory

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// CaptureMode is whether stock can be entered right now. Only a manager turns
// it on (from the dashboard), for stock taking and deliveries; outside it the
// stock figures can't be changed by hand.
type CaptureMode struct {
	On        bool       `json:"on"`
	Since     *time.Time `json:"since"`
	Until     *time.Time `json:"until"` // null: until turned off
	ChangedBy string     `json:"changed_by"`
	ChangedAt *time.Time `json:"changed_at"`
}

func (s *Store) CaptureMode(ctx context.Context, now time.Time) (CaptureMode, error) {
	var c CaptureMode
	var by *string
	var changed time.Time
	err := s.pool.QueryRow(ctx, `
		SELECT c.on_since, c.on_until, u.name, c.changed_at
		FROM capture_mode c LEFT JOIN users u ON u.id = c.changed_by WHERE c.id = 1`).
		Scan(&c.Since, &c.Until, &by, &changed)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, nil
	}
	if err != nil {
		return c, err
	}
	c.ChangedAt = &changed
	if by != nil {
		c.ChangedBy = *by
	}
	c.On = c.Since != nil && (c.Until == nil || now.Before(*c.Until))
	if !c.On {
		c.Since, c.Until = nil, nil
	}
	return c, nil
}

// SetCaptureMode turns capture mode on (until `until`, or until turned off
// when nil) or off.
func (s *Store) SetCaptureMode(ctx context.Context, by uuid.UUID, on bool, until *time.Time, now time.Time) error {
	var since *time.Time
	if on {
		since = &now
	} else {
		until = nil
	}
	_, err := s.pool.Exec(ctx, `
		INSERT INTO capture_mode (id, on_since, on_until, changed_by, changed_at) VALUES (1, $1, $2, $3, $4)
		ON CONFLICT (id) DO UPDATE SET on_since = EXCLUDED.on_since, on_until = EXCLUDED.on_until,
		       changed_by = EXCLUDED.changed_by, changed_at = EXCLUDED.changed_at`, since, until, by, now)
	return err
}

// RequireCaptureMode lets stock be entered only while capture mode is on.
func RequireCaptureMode(s *Store) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, err := s.CaptureMode(r.Context(), time.Now())
			if err != nil {
				httpx.WriteError(w, r, err)
				return
			}
			if !c.On {
				httpx.WriteError(w, r, &httpx.Error{Status: http.StatusForbidden, Code: "capture_mode_off",
					Message: "Stock entry is off. A manager can turn on stock capture from the dashboard."})
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// GetCaptureMode is GET /inventory/capture-mode.
func (h *Handler) GetCaptureMode(w http.ResponseWriter, r *http.Request) error {
	c, err := h.store.CaptureMode(r.Context(), time.Now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, c)
}

// SetCaptureMode is PUT /inventory/capture-mode (owner, admin, manager):
// {"on": true, "hours": 4} or {"on": true} (until turned off) or {"on": false}.
func (h *Handler) SetCaptureMode(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var in struct {
		On    bool `json:"on"`
		Hours *int `json:"hours"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	now := time.Now()
	var until *time.Time
	if in.On && in.Hours != nil {
		if *in.Hours < 1 || *in.Hours > 72 {
			return httpx.BadRequest("hours must be between 1 and 72")
		}
		t := now.Add(time.Duration(*in.Hours) * time.Hour)
		until = &t
	}
	if err := h.store.SetCaptureMode(r.Context(), p.UserID, in.On, until, now); err != nil {
		return err
	}
	return h.GetCaptureMode(w, r)
}
