package insights

import (
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store *Store
	now   func() time.Time
}

func NewHandler(store *Store) *Handler { return &Handler{store: store, now: time.Now} }

// Staff is GET /reports/staff?from=&to=&utc_offset=.
func (h *Handler) Staff(w http.ResponseWriter, r *http.Request) error {
	from, to, err := rangeParams(r, h.now(), 30)
	if err != nil {
		return err
	}
	offset, err := intParam(r, "utc_offset", 0, -14*60, 14*60)
	if err != nil {
		return err
	}
	items, err := h.store.Staff(r.Context(), from, to, offset)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

// Customers is GET /reports/customers?from=&to=&limit=.
func (h *Handler) Customers(w http.ResponseWriter, r *http.Request) error {
	from, to, err := rangeParams(r, h.now(), 30)
	if err != nil {
		return err
	}
	limit, err := intParam(r, "limit", 50, 1, 500)
	if err != nil {
		return err
	}
	items, sum, err := h.store.Customers(r.Context(), from, to, limit)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "summary": sum})
}

// Products is GET /reports/products?days=.
func (h *Handler) Products(w http.ResponseWriter, r *http.Request) error {
	days, err := intParam(r, "days", 30, 7, 365)
	if err != nil {
		return err
	}
	items, err := h.store.Products(r.Context(), days, h.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "window_days": days})
}

// SellThrough is GET /reports/products/{id}/deliveries?days=.
func (h *Handler) SellThrough(w http.ResponseWriter, r *http.Request) error {
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	days, err := intParam(r, "days", 180, 7, 730)
	if err != nil {
		return err
	}
	name, items, err := h.store.SellThrough(r.Context(), id, days, h.now())
	if errors.Is(err, ErrNotFound) {
		return httpx.NotFound("product not found")
	}
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"name": name, "items": items})
}

// Expiring is GET /inventory/expiring?days=&utc_offset=.
func (h *Handler) Expiring(w http.ResponseWriter, r *http.Request) error {
	days, err := intParam(r, "days", 30, 0, 365)
	if err != nil {
		return err
	}
	offset, err := intParam(r, "utc_offset", 0, -14*60, 14*60)
	if err != nil {
		return err
	}
	today := h.now().UTC().Add(time.Duration(offset) * time.Minute)
	items, err := h.store.Expiring(r.Context(), days, today)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

// rangeParams reads from/to (RFC 3339); the default is the last `days` days.
func rangeParams(r *http.Request, now time.Time, days int) (time.Time, time.Time, error) {
	from, to := now.AddDate(0, 0, -days), now.Add(time.Minute)
	for name, dst := range map[string]*time.Time{"from": &from, "to": &to} {
		if raw := r.URL.Query().Get(name); raw != "" {
			t, err := time.Parse(time.RFC3339, raw)
			if err != nil {
				return from, to, httpx.BadRequest(name + " must be an RFC 3339 time")
			}
			*dst = t
		}
	}
	if !to.After(from) {
		return from, to, httpx.BadRequest("to must be after from")
	}
	if to.Sub(from) > 400*24*time.Hour {
		return from, to, httpx.BadRequest("the range can be at most 400 days")
	}
	return from, to, nil
}

func intParam(r *http.Request, name string, fallback, lo, hi int) (int, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return fallback, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < lo || n > hi {
		return 0, httpx.BadRequest(name + " must be between " + strconv.Itoa(lo) + " and " + strconv.Itoa(hi))
	}
	return n, nil
}
