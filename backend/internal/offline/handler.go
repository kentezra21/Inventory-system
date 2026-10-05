// Package offline serves the POS terminals' sync: a catalog change feed and
// stock snapshot they pull, and a batch upload for sales made while offline.
package offline

import (
	"errors"
	"net/http"
	"strconv"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/products"
	"github.com/kentezra21/inventory-system/backend/internal/sales"
)

const (
	defaultPage = 500
	maxPage     = 1000
	maxBatch    = 50
)

type Handler struct {
	products *products.Store
	sales    *sales.Store
	events   events.Publisher
	now      func() time.Time
}

// NewHandler builds the sync handler; pub may be nil.
func NewHandler(p *products.Store, s *sales.Store, pub events.Publisher) *Handler {
	return &Handler{products: p, sales: s, events: pub, now: time.Now}
}

// Catalog pages through products changed since the cursor. Terminals loop
// until has_more is false and keep next_cursor for the next sync.
func (h *Handler) Catalog(w http.ResponseWriter, r *http.Request) error {
	since, err := products.ParseCursor(r.URL.Query().Get("since"))
	if err != nil {
		return err
	}
	limit := defaultPage
	if raw := r.URL.Query().Get("limit"); raw != "" {
		if limit, err = strconv.Atoi(raw); err != nil || limit < 1 || limit > maxPage {
			return httpx.BadRequest("limit must be between 1 and " + strconv.Itoa(maxPage))
		}
	}
	page, err := h.products.Changes(r.Context(), since, limit)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, page)
}

func (h *Handler) Stock(w http.ResponseWriter, r *http.Request) error {
	items, err := h.products.StockSnapshot(r.Context())
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"items": items})
}

// UploadSale is a sale made at the till, possibly while offline. Lines carry
// the price they were sold at. CashierID says who made the sale when that is
// not the uploader; only managers and above may upload others' sales.
type UploadSale struct {
	sales.CreateInput
	CashierID *uuid.UUID `json:"cashier_id"`
}

type Result struct {
	ClientSaleID uuid.UUID   `json:"client_sale_id"`
	Status       string      `json:"status"` // created, duplicate or rejected
	Error        string      `json:"error,omitempty"`
	Sale         *sales.Sale `json:"sale,omitempty"`
}

// Sales records a batch of uploaded sales, each in its own transaction. A
// sale that was already recorded comes back as a duplicate, so retrying a
// batch is safe. A sale that can never be recorded is rejected with a reason;
// the rest of the batch still goes through.
func (h *Handler) Sales(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var body struct {
		Sales []UploadSale `json:"sales"`
	}
	if err := httpx.Decode(r, &body); err != nil {
		return err
	}
	if len(body.Sales) == 0 || len(body.Sales) > maxBatch {
		return httpx.BadRequest("send between 1 and " + strconv.Itoa(maxBatch) + " sales")
	}

	results := make([]Result, 0, len(body.Sales))
	summary := events.Sync{UserID: p.UserID}
	defer func() {
		if h.events != nil && summary.Created+summary.Rejected > 0 {
			h.events.Publish(r.Context(), events.SyncCompleted, summary)
		}
	}()
	for _, up := range body.Sales {
		res := Result{ClientSaleID: up.ClientSaleID}
		sale, err := h.record(r, p, up)
		var he *httpx.Error
		switch {
		case err == nil:
			res.Status, res.Sale = "created", &sale
			if sale.Duplicate {
				res.Status = "duplicate"
			} else {
				summary.Created++
			}
		case errors.As(err, &he):
			res.Status, res.Error = "rejected", he.Message
			summary.Rejected++
		case db.IsForeignKeyViolation(err):
			res.Status, res.Error = "rejected", "unknown cashier or location"
			summary.Rejected++
		default:
			// Database trouble: stop here. Sales already recorded come back
			// as duplicates when the terminal retries.
			return err
		}
		results = append(results, res)
	}
	return httpx.JSON(w, http.StatusOK, map[string]any{"results": results})
}

func (h *Handler) record(r *http.Request, p auth.Principal, up UploadSale) (sales.Sale, error) {
	cashier := p.UserID
	if up.CashierID != nil && *up.CashierID != p.UserID {
		if p.Role != auth.RoleOwner && p.Role != auth.RoleAdmin && p.Role != auth.RoleManager {
			return sales.Sale{}, httpx.Forbidden("only managers can upload another cashier's sales")
		}
		cashier = *up.CashierID
	}
	in := up.CreateInput
	if err := in.Normalize(h.now()); err != nil {
		return sales.Sale{}, err
	}
	in.Offline = true
	return h.sales.Create(r.Context(), cashier, in)
}
