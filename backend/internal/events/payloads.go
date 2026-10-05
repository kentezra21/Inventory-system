package events

import (
	"context"
	"time"

	"github.com/google/uuid"
)

// Publisher is what stores and handlers publish through. *Bus implements it.
type Publisher interface {
	Publish(ctx context.Context, typ string, data any)
}

// Sale is the sale.created payload.
type Sale struct {
	SaleID      uuid.UUID `json:"sale_id"`
	ReceiptNo   int64     `json:"receipt_no"`
	LocationID  uuid.UUID `json:"location_id"`
	CashierID   uuid.UUID `json:"cashier_id"`
	CashierName string    `json:"cashier_name"`
	TotalCents  int64     `json:"total_cents"`
	ItemCount   float64   `json:"item_count"`
	Offline     bool      `json:"offline"`
	CreatedAt   time.Time `json:"created_at"`
}

// Stock is the stock.low payload: a product that has just dropped to its
// reorder level ("low") or run out ("out").
type Stock struct {
	ProductID    uuid.UUID `json:"product_id"`
	Name         string    `json:"name"`
	Qty          float64   `json:"qty"`
	ReorderLevel float64   `json:"reorder_level"`
	Status       string    `json:"status"`
}

// Sync is the sync.completed payload, sent after a POS terminal uploads
// sales it made offline.
type Sync struct {
	UserID   uuid.UUID `json:"user_id"`
	Created  int       `json:"created"`
	Rejected int       `json:"rejected"`
}

// StockStatus says whether qty is "out", "low" or "" (fine), using the same
// rule as the stock levels page.
func StockStatus(qty, reorderLevel float64) string {
	switch {
	case qty <= 0:
		return "out"
	case qty <= reorderLevel:
		return "low"
	}
	return ""
}

// BecameLow reports whether stock moving from before to after is news: it
// has just gone low, or gone from low to out.
func BecameLow(before, after, reorderLevel float64) (string, bool) {
	rank := map[string]int{"": 0, "low": 1, "out": 2}
	was, now := StockStatus(before, reorderLevel), StockStatus(after, reorderLevel)
	return now, rank[now] > rank[was]
}
