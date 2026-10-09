package sales

import (
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store *Store
	now   func() time.Time
	// archive reports whether the plan keeps the receipt archive; nil allows it.
	archive func() bool
	// credit reports whether the plan allows selling on credit; nil allows it.
	credit func() bool
}

func NewHandler(store *Store) *Handler { return &Handler{store: store, now: time.Now} }

// WithArchiveCheck limits receipts older than yesterday to plans with the
// receipt archive.
func (h *Handler) WithArchiveCheck(allowed func() bool) *Handler {
	h.archive = allowed
	return h
}

// WithCreditCheck limits selling on credit to plans that include it.
func (h *Handler) WithCreditCheck(allowed func() bool) *Handler {
	h.credit = allowed
	return h
}

// archiveAllowed: recent receipts are always available (the till's Today
// page, the live feed); older ones need the archive.
func (h *Handler) archiveAllowed(rg Range) error {
	if h.archive == nil || h.archive() || !rg.From.Before(h.now().Add(-48*time.Hour)) {
		return nil
	}
	return &httpx.Error{Status: http.StatusForbidden, Code: "plan_feature",
		Message: "Older receipts are kept in the receipt archive, part of NK Flow Pro."}
}

func principal(r *http.Request) (auth.Principal, error) {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return p, httpx.Unauthorized("not authenticated")
	}
	return p, nil
}

// canSeeAll reports whether the caller may see every cashier's sales and
// costs. Cashiers only see their own sales.
func canSeeAll(role auth.Role) bool {
	return role == auth.RoleOwner || role == auth.RoleAdmin || role == auth.RoleManager
}

func (h *Handler) Create(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	var in CreateInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Normalize(h.now()); err != nil {
		return err
	}
	if in.HasCredit() {
		if err := h.creditAllowed(); err != nil {
			return err
		}
	}
	sale, err := h.store.Create(r.Context(), p.UserID, in)
	if err != nil {
		return err
	}
	status := http.StatusCreated
	if sale.Duplicate {
		status = http.StatusOK
	}
	return httpx.JSON(w, status, sale)
}

func (h *Handler) Get(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid sale id")
	}
	sale, err := h.store.Get(r.Context(), id)
	if err != nil {
		return err
	}
	if !canSeeAll(p.Role) && sale.CashierID != p.UserID {
		return httpx.NotFound("sale not found")
	}
	return httpx.JSON(w, http.StatusOK, sale)
}

// scope reads from/to, location_id and cashier_id, and limits cashiers to
// their own sales.
func (h *Handler) scope(r *http.Request) (Range, auth.Principal, error) {
	p, err := principal(r)
	if err != nil {
		return Range{}, p, err
	}
	rg, err := parseRange(r, h.now())
	if err != nil {
		return rg, p, err
	}
	if rg.LocationID, err = uuidParam(r, "location_id"); err != nil {
		return rg, p, err
	}
	if canSeeAll(p.Role) {
		if rg.CashierID, err = uuidParam(r, "cashier_id"); err != nil {
			return rg, p, err
		}
	} else {
		rg.CashierID = &p.UserID
	}
	return rg, p, nil
}

func (h *Handler) List(w http.ResponseWriter, r *http.Request) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	limit, err := intParam(r, "limit", 50, 1, 200)
	if err != nil {
		return err
	}
	offset, err := intParam(r, "offset", 0, 0, 1_000_000)
	if err != nil {
		return err
	}
	if err := h.archiveAllowed(rg); err != nil {
		return err
	}
	q := r.URL.Query().Get("q")
	if len(q) > 80 {
		return httpx.BadRequest("q is too long")
	}
	items, err := h.store.Search(r.Context(), rg, q, limit, offset)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

// RecordCopy is POST /sales/{id}/copies: someone opened or reprinted a
// receipt. Kept for auditing.
func (h *Handler) RecordCopy(w http.ResponseWriter, r *http.Request) error {
	p, err := principal(r)
	if err != nil {
		return err
	}
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if len(in.Reason) > 200 {
		return httpx.BadRequest("reason is too long")
	}
	if err := h.store.RecordCopy(r.Context(), id, p.UserID, in.Reason); err != nil {
		return err
	}
	copies, err := h.store.Copies(r.Context(), id)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, map[string]any{"items": copies})
}

// Copies is GET /sales/{id}/copies: who has opened copies of a receipt.
func (h *Handler) Copies(w http.ResponseWriter, r *http.Request) error {
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return httpx.BadRequest("invalid id")
	}
	copies, err := h.store.Copies(r.Context(), id)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": copies})
}

func (h *Handler) Summary(w http.ResponseWriter, r *http.Request) error {
	rg, p, err := h.scope(r)
	if err != nil {
		return err
	}
	sum, err := h.store.Summary(r.Context(), rg, canSeeAll(p.Role))
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, sum)
}

// Reports (owner, admin, manager) ------------------------------------------

func (h *Handler) Daily(w http.ResponseWriter, r *http.Request) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	days, err := intParam(r, "days", 14, 1, 366)
	if err != nil {
		return err
	}
	offset, err := offsetParam(r)
	if err != nil {
		return err
	}
	items, err := h.store.Daily(r.Context(), days, offset, h.now(), rg)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

// Hourly is the sales in the range by hour of the shop's day.
func (h *Handler) Hourly(w http.ResponseWriter, r *http.Request) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	offset, err := offsetParam(r)
	if err != nil {
		return err
	}
	items, err := h.store.Hourly(r.Context(), rg, offset)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (h *Handler) ByCashier(w http.ResponseWriter, r *http.Request) error {
	return h.breakdown(w, r, ByCashier)
}

func (h *Handler) ByLocation(w http.ResponseWriter, r *http.Request) error {
	return h.breakdown(w, r, ByLocation)
}

func (h *Handler) breakdown(w http.ResponseWriter, r *http.Request, by GroupBy) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	items, err := h.store.Breakdown(r.Context(), rg, by)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "by": by})
}

func (h *Handler) TopProducts(w http.ResponseWriter, r *http.Request) error {
	rg, _, err := h.scope(r)
	if err != nil {
		return err
	}
	limit, err := intParam(r, "limit", 10, 1, 100)
	if err != nil {
		return err
	}
	items, err := h.store.TopProducts(r.Context(), rg, limit)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (h *Handler) StockValue(w http.ResponseWriter, r *http.Request) error {
	v, err := h.store.StockValue(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, v)
}

func (h *Handler) Forecast(w http.ResponseWriter, r *http.Request) error {
	window, err := intParam(r, "days", 28, 1, 365)
	if err != nil {
		return err
	}
	cover, err := intParam(r, "cover", 14, 1, 365)
	if err != nil {
		return err
	}
	items, err := h.store.Forecast(r.Context(), window, cover, h.now())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "window_days": window, "cover_days": cover})
}

// parseRange reads from/to (RFC 3339). Defaults to the last 24 hours.
func parseRange(r *http.Request, now time.Time) (Range, error) {
	q := r.URL.Query()
	rg := Range{From: now.Add(-24 * time.Hour), To: now.Add(time.Minute)}
	for _, f := range []struct {
		name string
		dst  *time.Time
	}{{"from", &rg.From}, {"to", &rg.To}} {
		if raw := q.Get(f.name); raw != "" {
			t, err := time.Parse(time.RFC3339, raw)
			if err != nil {
				return rg, httpx.BadRequest(f.name + " must be an RFC 3339 time")
			}
			*f.dst = t
		}
	}
	if !rg.To.After(rg.From) {
		return rg, httpx.BadRequest("to must be after from")
	}
	return rg, nil
}

// offsetParam reads utc_offset: minutes east of UTC, so days and hours follow
// the shop's clock.
func offsetParam(r *http.Request) (int, error) { return intParam(r, "utc_offset", 0, -14*60, 14*60) }

// uuidParam reads an optional UUID query parameter; nil when absent.
func uuidParam(r *http.Request, name string) (*uuid.UUID, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return nil, nil
	}
	id, err := uuid.Parse(raw)
	if err != nil {
		return nil, httpx.BadRequest("invalid " + name)
	}
	return &id, nil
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
