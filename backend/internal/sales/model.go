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

	maxPriceCents = 1e12
)

var paymentMethods = map[string]bool{"cash": true, "card": true, "mobile": true, "other": true, "credit": true}

// Payment statuses of a sale: anything owed on credit makes it unpaid until
// money comes in, partial while some is still owed.
const (
	PaymentPaid    = "paid"
	PaymentPartial = "partial"
	PaymentUnpaid  = "unpaid"
)

type Sale struct {
	ID            uuid.UUID `json:"id"`
	ClientSaleID  uuid.UUID `json:"client_sale_id"`
	ReceiptNo     int64     `json:"receipt_no"`
	LocationID    uuid.UUID `json:"location_id"`
	CashierID     uuid.UUID `json:"cashier_id"`
	CashierName   string    `json:"cashier_name"`
	SubtotalCents int64     `json:"subtotal_cents"` // excluding tax, after discount
	TaxCents      int64     `json:"tax_cents"`
	DiscountCents int64     `json:"discount_cents"`
	TotalCents    int64     `json:"total_cents"` // what the customer pays
	Status        string    `json:"status"`
	NeedsReview   bool      `json:"needs_review"` // sold more than was on hand
	CreatedAt     time.Time `json:"created_at"`
	CustomerName  string    `json:"customer_name"`
	CustomerPhone string    `json:"customer_phone"`
	Items         []Item    `json:"items"`
	Payments      []Payment `json:"payments"`
	// Credit: what was owed when the sale was made, what has been paid off
	// since, what's still owed, and so unpaid / partial / paid.
	CreditCents    int64           `json:"credit_cents"`
	RepaidCents    int64           `json:"repaid_cents"`
	BalanceCents   int64           `json:"balance_cents"`
	PaymentStatus  string          `json:"payment_status"`
	CreditPayments []CreditPayment `json:"credit_payments,omitempty"` // only on one sale
	ItemCount      float64         `json:"item_count"`
	ChangeCents    *int64          `json:"change_cents,omitempty"` // only on create: cash to hand back
	Duplicate      bool            `json:"duplicate,omitempty"`    // only on create: already recorded
	StockAfter     []StockQty      `json:"stock_after,omitempty"`  // only on create: on hand after the sale
}

type Item struct {
	ProductID      uuid.UUID `json:"product_id"`
	Name           string    `json:"name"`
	Qty            float64   `json:"qty"`
	Unit           string    `json:"unit"` // the product's, when it was sold: pcs, m, kg…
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
	ClientSaleID  uuid.UUID  `json:"client_sale_id"`
	LocationID    *uuid.UUID `json:"location_id"`
	CreatedAt     *time.Time `json:"created_at"`
	DiscountCents int64      `json:"discount_cents"`
	// An optional customer, for customer reports and finding receipts.
	CustomerName  string        `json:"customer_name"`
	CustomerPhone string        `json:"customer_phone"`
	Items         []ItemInput   `json:"items"`
	Payments      []PaymentLine `json:"payments"`

	// Offline marks a sale made at a till while it was offline and uploaded
	// later (POST /sync/sales). Its lines keep the price, tax and name they
	// were sold at, products retired since are still accepted, and payments
	// that don't add up flag the sale for review instead of rejecting it:
	// the customer has already paid and left.
	Offline bool `json:"-"`
}

type ItemInput struct {
	ProductID uuid.UUID `json:"product_id"`
	Qty       float64   `json:"qty"`

	// Snapshot of the line as sold; only used for offline sales. Missing
	// values fall back to the catalog.
	UnitPriceCents *int64 `json:"unit_price_cents,omitempty"`
	TaxRateBP      *int   `json:"tax_rate_bp,omitempty"`
	Name           string `json:"name,omitempty"`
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
		if it.UnitPriceCents != nil && (*it.UnitPriceCents < 0 || *it.UnitPriceCents > maxPriceCents) {
			return httpx.BadRequest("unit_price_cents is out of range")
		}
		if it.TaxRateBP != nil && (*it.TaxRateBP < 0 || *it.TaxRateBP > 10000) {
			return httpx.BadRequest("tax_rate_bp must be between 0 and 10000")
		}
		it.Name = strings.TrimSpace(it.Name)
		if len(it.Name) > 200 {
			it.Name = it.Name[:200]
		}
		if i, ok := index[it.ProductID]; ok {
			merged[i].Qty += q // the first line's snapshot wins
		} else {
			index[it.ProductID] = len(merged)
			it.Qty = q
			merged = append(merged, it)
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
			return httpx.BadRequest("payment method must be cash, card, mobile, other or credit")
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
	in.CustomerName = strings.TrimSpace(in.CustomerName)
	if len(in.CustomerName) > 80 {
		in.CustomerName = in.CustomerName[:80]
	}
	in.CustomerPhone = NormalizePhone(in.CustomerPhone)
	if len(in.CustomerPhone) > 20 {
		return httpx.BadRequest("customer_phone is too long")
	}
	if in.CustomerName != "" && in.CustomerPhone == "" && !in.Offline {
		return httpx.BadRequest("add the customer's phone number too, so their visits can be counted")
	}
	if in.HasCredit() && !in.Offline && (in.CustomerName == "" || in.CustomerPhone == "") {
		return httpx.BadRequest("a sale on credit needs the customer's name and phone number")
	}
	return nil
}

// HasCredit reports whether any of the sale is paid on credit.
func (in *CreateInput) HasCredit() bool {
	for _, p := range in.Payments {
		if p.Method == "credit" {
			return true
		}
	}
	return false
}

// paymentStatus is unpaid while none of the sale has been paid, partial
// while some of it is still owed, and paid once nothing is.
func paymentStatus(total, credit, repaid int64) string {
	switch balance := credit - repaid; {
	case balance <= 0:
		return PaymentPaid
	case balance >= total:
		return PaymentUnpaid
	default:
		return PaymentPartial
	}
}

// NormalizePhone keeps digits and a leading +, so "0712 345-678" and
// "0712345678" are the same customer.
func NormalizePhone(s string) string {
	var b strings.Builder
	for i, r := range strings.TrimSpace(s) {
		if r >= '0' && r <= '9' || (r == '+' && i == 0) {
			b.WriteRune(r)
		}
	}
	return b.String()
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
	return netOfChange(payments, change), change, nil
}

// settleOffline is settle for a sale that has already happened: it never
// fails. It hands back as much change as the cash allows and reports whether
// the payments didn't add up, so the sale can be flagged for review.
func settleOffline(payments []PaymentLine, total int64) ([]Payment, int64, bool) {
	var paid, cash int64
	for _, p := range payments {
		paid += p.AmountCents
		if p.Method == "cash" {
			cash += p.AmountCents
		}
	}
	change := max(0, min(paid-total, cash))
	return netOfChange(payments, change), change, paid-change != total
}

// netOfChange takes the change out of the cash payments.
func netOfChange(payments []PaymentLine, change int64) []Payment {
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
	return out
}
