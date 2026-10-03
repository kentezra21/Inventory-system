package products

import (
	"net/http"
	"strconv"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store *Store
}

func NewHandler(store *Store) *Handler { return &Handler{store: store} }

func (h *Handler) List(w http.ResponseWriter, r *http.Request) error {
	q := r.URL.Query()
	limit := intParam(q.Get("limit"), 50)
	if limit < 1 || limit > 200 {
		return httpx.BadRequest("limit must be between 1 and 200")
	}
	offset := intParam(q.Get("offset"), 0)
	if offset < 0 {
		return httpx.BadRequest("offset must be >= 0")
	}
	items, err := h.store.List(r.Context(), ListParams{Query: q.Get("q"), Limit: limit, Offset: offset})
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

func (h *Handler) Get(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	p, err := h.store.Get(r.Context(), id)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}

func (h *Handler) ByBarcode(w http.ResponseWriter, r *http.Request) error {
	code, err := NormalizeBarcode(chi.URLParam(r, "code"))
	if err != nil {
		return err
	}
	p, err := h.store.ByBarcode(r.Context(), code)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}

func (h *Handler) Create(w http.ResponseWriter, r *http.Request) error {
	var in CreateInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Normalize(); err != nil {
		return err
	}
	p, err := h.store.Create(r.Context(), in)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusCreated, p)
}

func (h *Handler) Update(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var in UpdateInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := in.Normalize(); err != nil {
		return err
	}
	p, err := h.store.Update(r.Context(), id, in)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}

func (h *Handler) AddBarcode(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	var req struct {
		Barcode string `json:"barcode"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		return err
	}
	code, err := NormalizeBarcode(req.Barcode)
	if err != nil {
		return err
	}
	p, err := h.store.AddBarcode(r.Context(), id, code)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}

func (h *Handler) RemoveBarcode(w http.ResponseWriter, r *http.Request) error {
	id, err := idParam(r)
	if err != nil {
		return err
	}
	code, err := NormalizeBarcode(chi.URLParam(r, "code"))
	if err != nil {
		return err
	}
	p, err := h.store.RemoveBarcode(r.Context(), id, code)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, p)
}

func idParam(r *http.Request) (uuid.UUID, error) {
	id, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		return uuid.Nil, httpx.BadRequest("invalid product id")
	}
	return id, nil
}

func intParam(s string, fallback int) int {
	if s == "" {
		return fallback
	}
	n, err := strconv.Atoi(s)
	if err != nil {
		return -1
	}
	return n
}
