package entitlement

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// DeviceHeader carries the app's stable per-install device id.
const DeviceHeader = "X-Device-Id"

// Locked is the error for features a lapsed subscription turns off.
func Locked(s license.State) *httpx.Error {
	code, msg := "subscription_locked", "This shop's NK Flow subscription is paused."
	switch s.Billing {
	case license.BillingLocked:
		msg = "This shop's NK Flow subscription has expired."
	case license.BillingNotActivated:
		code, msg = "not_activated", "This shop isn't activated yet. The owner can activate it with the sign-up code from NK Flow."
	case license.BillingOffline:
		code, msg = "licence_offline", "This shop's server hasn't reached NK Flow for a month, so its licence can't be renewed. "+
			"Connect the server to the internet."
	}
	if s.Support != "" {
		msg += " " + s.Support
	}
	return &httpx.Error{Status: http.StatusPaymentRequired, Code: code, Message: msg}
}

// RequireUnlocked refuses requests while the subscription is locked: new
// sales, the manager's reports and the live dashboard feed.
func RequireUnlocked(m *Manager) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if s := m.State(); s.Locked {
				httpx.WriteError(w, r, Locked(s))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// RequireCaptureDevice lets only registered scanning devices enter stock,
// when the plan limits them.
func RequireCaptureDevice(m *Manager) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if m.State().MaxCaptureDevices == 0 {
				next.ServeHTTP(w, r)
				return
			}
			ok, err := m.mayCapture(r.Context(), r)
			if err != nil {
				httpx.WriteError(w, r, err)
				return
			}
			if !ok {
				httpx.WriteError(w, r, &httpx.Error{Status: http.StatusForbidden, Code: "not_capture_device",
					Message: "You aren't set up for scanning and stock entry. A manager can allow you, " +
						"or use a device that is set up."})
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// Device is one device allowed to scan and enter stock.
type Device struct {
	ID         string    `json:"id"`
	Name       string    `json:"name"`
	Platform   string    `json:"platform"`
	CreatedAt  time.Time `json:"created_at"`
	LastSeenAt time.Time `json:"last_seen_at"`
}

func (m *Manager) isCaptureDevice(ctx context.Context, id string) (bool, error) {
	if id == "" {
		return false, nil
	}
	tag, err := m.pool.Exec(ctx, `UPDATE capture_devices SET last_seen_at = now() WHERE device_id = $1`, id)
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() == 1, nil
}

// isCaptureStaff is whether the user may scan wherever they sign in.
func (m *Manager) isCaptureStaff(ctx context.Context, id uuid.UUID) (bool, error) {
	var ok bool
	err := m.pool.QueryRow(ctx, `SELECT can_scan AND active FROM users WHERE id = $1`, id).Scan(&ok)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return ok, err
}

// mayCapture is whether the request may scan and enter stock: from a
// registered device, or by a person a manager allowed to scan.
func (m *Manager) mayCapture(ctx context.Context, r *http.Request) (bool, error) {
	if p, ok := auth.PrincipalFrom(ctx); ok {
		if yes, err := m.isCaptureStaff(ctx, p.UserID); err != nil || yes {
			return yes, err
		}
	}
	return m.isCaptureDevice(ctx, r.Header.Get(DeviceHeader))
}

func (m *Manager) Devices(ctx context.Context) ([]Device, error) {
	rows, err := m.pool.Query(ctx, `
		SELECT device_id, name, platform, created_at, last_seen_at FROM capture_devices ORDER BY created_at`)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Device, error) {
		var d Device
		return d, row.Scan(&d.ID, &d.Name, &d.Platform, &d.CreatedAt, &d.LastSeenAt)
	})
	if items == nil {
		items = []Device{}
	}
	return items, err
}

// DeviceCount is how many scanning slots are in use: registered devices and
// the staff allowed to scan.
func (m *Manager) DeviceCount(ctx context.Context) (int, error) {
	var n int
	return n, m.pool.QueryRow(ctx, `
		SELECT (SELECT count(*) FROM capture_devices) + (SELECT count(*) FROM users WHERE can_scan AND active)`).Scan(&n)
}

var errDeviceLimit = errors.New("device limit reached")

// claim registers a device, unless the plan's limit is reached. The check
// and the insert share a lock so two devices can't take the last slot.
func (m *Manager) claim(ctx context.Context, id, name, platform string, by uuid.UUID, limit int) error {
	tx, err := m.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	if _, err := tx.Exec(ctx, `LOCK TABLE capture_devices IN SHARE ROW EXCLUSIVE MODE`); err != nil {
		return err
	}
	var exists bool
	var n int
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM capture_devices WHERE device_id = $1), count(*) FROM capture_devices`, id).
		Scan(&exists, &n); err != nil {
		return err
	}
	var staff int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM users WHERE can_scan AND active`).Scan(&staff); err != nil {
		return err
	}
	if !exists && limit > 0 && n+staff >= limit {
		return errDeviceLimit
	}
	if _, err := tx.Exec(ctx, `
		INSERT INTO capture_devices (device_id, name, platform, registered_by) VALUES ($1, $2, $3, $4)
		ON CONFLICT (device_id) DO UPDATE SET name = EXCLUDED.name, platform = EXCLUDED.platform, last_seen_at = now()`,
		id, name, platform, by); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// Handler serves the license and device endpoints.
type Handler struct{ m *Manager }

func NewHandler(m *Manager) *Handler { return &Handler{m: m} }

// License is GET /license: the shop's plan and billing for the apps, and
// whether the calling device may scan.
func (h *Handler) License(w http.ResponseWriter, r *http.Request) error {
	s := h.m.State()
	used, err := h.m.DeviceCount(r.Context())
	if err != nil {
		return err
	}
	capture := s.MaxCaptureDevices == 0
	if !capture {
		if capture, err = h.m.isCaptureDevice(r.Context(), r.Header.Get(DeviceHeader)); err != nil {
			return err
		}
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{
		"license": s, "catalog": license.Catalog,
		"device":  map[string]any{"id": r.Header.Get(DeviceHeader), "capture": capture},
		"devices": map[string]int{"used": used, "max": s.MaxCaptureDevices},
	})
}

// Devices is GET /devices (managers).
func (h *Handler) Devices(w http.ResponseWriter, r *http.Request) error {
	items, err := h.m.Devices(r.Context())
	if err != nil {
		return err
	}
	used, err := h.m.DeviceCount(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "max": h.m.State().MaxCaptureDevices, "used": used})
}

// Claim is POST /devices: a manager sets up the device they're using for
// scanning and stock entry.
func (h *Handler) Claim(w http.ResponseWriter, r *http.Request) error {
	p, _ := auth.PrincipalFrom(r.Context())
	id := strings.TrimSpace(r.Header.Get(DeviceHeader))
	if len(id) < 8 || len(id) > 64 {
		return httpx.BadRequest("this app didn't send a device id; update the app")
	}
	var in struct {
		Name     string `json:"name"`
		Platform string `json:"platform"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" || len(in.Name) > 80 || len(in.Platform) > 40 {
		return httpx.BadRequest("give the device a name (up to 80 characters)")
	}
	s := h.m.State()
	err := h.m.claim(r.Context(), id, in.Name, in.Platform, p.UserID, s.MaxCaptureDevices)
	if errors.Is(err, errDeviceLimit) {
		plan := "Basic allows 1 scanning device"
		if s.Plan == license.PlanPro {
			plan = "Your plan allows " + strconv.Itoa(s.MaxCaptureDevices) + " scanning devices"
		}
		return &httpx.Error{Status: http.StatusConflict, Code: "device_limit",
			Message: plan + ". Remove one first, or upgrade to add more."}
	}
	if err != nil {
		return err
	}
	return h.Devices(w, r)
}

// Release is DELETE /devices/{id} (managers).
func (h *Handler) Release(w http.ResponseWriter, r *http.Request) error {
	tag, err := h.m.pool.Exec(r.Context(), `DELETE FROM capture_devices WHERE device_id = $1`, chi.URLParam(r, "id"))
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return httpx.NotFound("device not found")
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// FeatureLocked is the error for a Pro feature the shop's plan doesn't include.
func FeatureLocked(s license.State, f license.Feature) *httpx.Error {
	label := string(f)
	for _, c := range license.Catalog {
		if c.Key == f {
			label = c.Label
		}
	}
	msg := label + " is part of NK Flow Pro."
	if s.Support != "" {
		msg += " " + s.Support
	}
	return &httpx.Error{Status: http.StatusForbidden, Code: "plan_feature", Message: msg}
}

// RequireFeature refuses requests when the plan doesn't include f.
func RequireFeature(m *Manager, f license.Feature) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if s := m.State(); !s.Has(f) {
				httpx.WriteError(w, r, FeatureLocked(s, f))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// Has reports whether the shop's plan includes f, for handlers that check
// part of a request.
func (m *Manager) Has(f license.Feature) bool { return m.State().Has(f) }
