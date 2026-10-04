// Package sales records POS sales and reports on them.
//
// Shelf prices are tax-inclusive. A sale-level discount is spread over the
// lines in proportion to their value, and tax is worked out on what the
// customer actually paid. Every stock-tracked line writes a negative "sale"
// stock movement in the same transaction as the sale.
package sales

import (
	"math"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

const (
	maxLines = 500
	maxQty   = 1e6
)

var paymentMethods = map[string]bool{"cash": true, "card": true, "mobile": true, "other": true}

type Sale struct {
	ID            uuid.UUID  `json:"id"`
	ClientSaleID  uuid.UUID  `json:"client_sale_id"`
	ReceiptNo     int64      `json:"receipt_no"`
	LocationID    uuid.UUID  `json:"location_id"`
	CashierID     uuid.UUID  `json:"cashier_id"`
	CashierName   string     `json:"cashier_name"`
	SubtotalCents int64      `json:"subtotal_cents"` // excluding tax, after discount
	TaxCents      int64      `json:"tax_cents"`
	DiscountCents int64      `json:"discount_cents"`
	TotalCents    int64      `json:"total_cents"` // what the customer pays
	Status        string     `json:"status"`
	NeedsReview   bool       `json:"needs_review"` // sold more than was on hand
	CreatedAt     time.Time  `json:"created_at"`
	Items         []Item     `json:"items"`
	Payments      []Payment  `json:"payments"`
	ItemCount     float64    `json:"item_count"`
	ChangeCents   *int64     `json:"change_cents,omitempty"` // only on create: cash to hand back
	Duplicate     bool       `json:"duplicate,omitempty"`    // only on create: already recorded
	StockAfter    []StockQty `json:"stock_after,omitempty"`  // only on create: on hand after the sale
}

type Item struct {
	ProductID      uuid.UUID `json:"product_id"`
	Name           string    `json:"name"`
	Qty            float64   `json:"qty"`
	UnitPriceCents int64     `json:"unit_price_cents"`
	TaxRateBP      int       `json:"tax_rate_bp"`
	LineTotalCents int64     `json:"line_total_cents"` // before the sale discount
}

type Payment struct {
	Method      string `json:"method"`
	AmountCents int64  `json:"amount_cents"`
	Reference   string `json:"reference"`
}

type StockQty struct {
	ProductID    uuid.UUID `json:"product_id"`
	Qty          float64   `json:"qty"`
	ReorderLevel float64   `json:"reorder_level"`
}

type CreateInput struct {
	ClientSaleID  uuid.UUID     `json:"client_sale_id"`
	LocationID    *uuid.UUID    `json:"location_id"`
	CreatedAt     *time.Time    `json:"created_at"`
	DiscountCents int64         `json:"discount_cents"`
	Items         []ItemInput   `json:"items"`
	Payments      []PaymentLine `json:"payments"`
}

type ItemInput struct {
	ProductID uuid.UUID `json:"product_id"`
	Qty       float64   `json:"qty"`
}

type PaymentLine struct {
	Method      string `json:"method"`
	AmountCents int64  `json:"amount_cents"` // for cash: what was handed over
	Reference   string `json:"reference"`
}

func (in *CreateInput) Normalize(now time.Time) error {
	if in.ClientSaleID == uuid.Nil {
		return httpx.BadRequest("client_sale_id is required")
	}
	if len(in.Items) == 0 || len(in.Items) > maxLines {
		return httpx.BadRequest("a sale needs between 1 and 500 items")
	}
	// Merge repeated products so each appears once.
	merged := []ItemInput{}
	index := map[uuid.UUID]int{}
	for _, it := range in.Items {
		if it.ProductID == uuid.Nil {
			return httpx.BadRequest("every item needs a product_id")
		}
		q := math.Round(it.Qty*1000) / 1000
		if math.IsNaN(q) || q <= 0 || q > maxQty {
			return httpx.BadRequest("item quantities must be greater than 0")
		}
		if i, ok := index[it.ProductID]; ok {
			merged[i].Qty += q
		} else {
			index[it.ProductID] = len(merged)
			merged = append(merged, ItemInput{ProductID: it.ProductID, Qty: q})
		}
	}
	in.Items = merged
	if in.DiscountCents < 0 {
		return httpx.BadRequest("discount_cents cannot be negative")
	}
	for i := range in.Payments {
		p := &in.Payments[i]
		p.Method = strings.ToLower(strings.TrimSpace(p.Method))
		p.Reference = strings.TrimSpace(p.Reference)
		if !paymentMethods[p.Method] {
			return httpx.BadRequest("payment method must be cash, card, mobile or other")
		}
		if p.AmountCents <= 0 {
			return httpx.BadRequest("payment amounts must be greater than 0")
		}
		if len(p.Reference) > 100 {
			return httpx.BadRequest("payment reference is too long")
		}
	}
	if in.CreatedAt == nil || in.CreatedAt.After(now.Add(5*time.Minute)) {
		in.CreatedAt = &now
	}
	return nil
}

// pricedLine is a sale line priced from the catalog.
type pricedLine struct {
	Item
	trackStock bool
	costCents  int64
}

// totals spreads the discount over the lines by value and returns the tax
// included in what is paid. Shelf prices include tax:
// tax = paid × rate / (1 + rate).
func totals(lines []pricedLine, discount int64) (gross, total, tax int64) {
	for _, l := range lines {
		gross += l.LineTotalCents
	}
	total = gross - discount
	remaining := discount
	for i, l := range lines {
		share := int64(0)
		if gross > 0 {
			if i == len(lines)-1 {
				share = remaining // rounding leftovers land on the last line
			} else {
				share = int64(math.Round(float64(discount) * float64(l.LineTotalCents) / float64(gross)))
				remaining -= share
			}
		}
		paid := l.LineTotalCents - share
		tax += int64(math.Round(float64(paid) * float64(l.TaxRateBP) / float64(10000+l.TaxRateBP)))
	}
	return gross, total, tax
}

// settle checks payments cover the total. Overpaying is only allowed in cash,
// and the excess comes back as change; the stored cash amount is net of change.
func settle(payments []PaymentLine, total int64) ([]Payment, int64, error) {
	var paid, cash int64
	for _, p := range payments {
		paid += p.AmountCents
		if p.Method == "cash" {
			cash += p.AmountCents
		}
	}
	if paid < total {
		return nil, 0, httpx.BadRequest("payments don't cover the total")
	}
	change := paid - total
	if change > cash {
		return nil, 0, httpx.BadRequest("only cash payments can exceed the total")
	}
	out := make([]Payment, 0, len(payments))
	left := change
	for _, p := range payments {
		amount := p.AmountCents
		if p.Method == "cash" && left > 0 {
			d := min(left, amount)
			amount -= d
			left -= d
		}
		if amount > 0 {
			out = append(out, Payment{Method: p.Method, AmountCents: amount, Reference: p.Reference})
		}
	}
	return out, change, nil
}
