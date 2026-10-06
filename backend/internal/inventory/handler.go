package inventory

import (
	"net/http"
	"strconv"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store *Store
	// expiry reports whether the plan includes expiry tracking; nil allows it.
	expiry func() bool
}

func NewHandler(store *Store) *Handler { return &Handler{store: store} }

// WithExpiryCheck makes expiry dates on deliveries depend on the plan.
func (h *Handler) WithExpiryCheck(allowed func() bool) *Handler {
	h.expiry = allowed
	return h
}

func (h *Handler) Locations(w http.ResponseWriter, r *http.Request) error {
	items, err := h.store.Locations(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (h *Handler) Record(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var in BatchInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Normalize(); err != nil {
		return err
	}
	if in.HasExpiry() && h.expiry != nil && !h.expiry() {
		return &httpx.Error{Status: http.StatusForbidden, Code: "plan_feature",
			Message: "Expiry tracking is part of Dukaflow Pro."}
	}
	items, err := h.store.Record(r.Context(), p.UserID, in)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, map[string]any{"items": items})
}

func (h *Handler) Levels(w http.ResponseWriter, r *http.Request) error {
	q := r.URL.Query()
	limit, offset, err := page(q.Get("limit"), q.Get("offset"))
	if err != nil {
		return err
	}
	status := q.Get("status")
	if status != "" && status != "low" && status != "out" {
		return httpx.BadRequest(`status must be "low" or "out"`)
	}
	loc, err := optionalUUID(q.Get("location_id"), "location_id")
	if err != nil {
		return err
	}
	items, sum, locID, err := h.store.Levels(r.Context(), LevelParams{
		LocationID: loc, Query: q.Get("q"), Status: status, Limit: limit, Offset: offset,
	})
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items, "summary": sum, "location_id": locID})
}

func (h *Handler) Movements(w http.ResponseWriter, r *http.Request) error {
	q := r.URL.Query()
	limit, _, err := page(q.Get("limit"), "")
	if err != nil {
		return err
	}
	product, err := optionalUUID(q.Get("product_id"), "product_id")
	if err != nil {
		return err
	}
	items, err := h.store.Movements(r.Context(), MovementParams{ProductID: product, Limit: limit})
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func page(rawLimit, rawOffset string) (limit, offset int, err error) {
	limit, offset = 50, 0
	if rawLimit != "" {
		if limit, err = strconv.Atoi(rawLimit); err != nil || limit < 1 || limit > 200 {
			return 0, 0, httpx.BadRequest("limit must be between 1 and 200")
		}
	}
	if rawOffset != "" {
		if offset, err = strconv.Atoi(rawOffset); err != nil || offset < 0 {
			return 0, 0, httpx.BadRequest("offset must be >= 0")
		}
	}
	return limit, offset, nil
}

func optionalUUID(raw, name string) (*uuid.UUID, error) {
	if raw == "" {
		return nil, nil
	}
	id, err := uuid.Parse(raw)
	if err != nil {
		return nil, httpx.BadRequest("invalid " + name)
	}
	return &id, nil
}
