// Package inventory records stock movements and reports stock levels.
//
// Stock is a ledger: every change is a stock_movements row, and stock_levels
// is updated in the same transaction. Quantities are numeric(14,3) in the
// database (fractional units such as kilograms are allowed) and JSON numbers
// rounded to 3 decimals on the wire.
package inventory

import (
	"math"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

const (
	TypeReceive = "receive"
	TypeAdjust  = "adjust"

	maxItems   = 200
	maxNoteLen = 500
	maxQty     = 1e9
)

type Location struct {
	ID   uuid.UUID `json:"id"`
	Name string    `json:"name"`
	Kind string    `json:"kind"`
}

// Level is a product's on-hand quantity at one location.
type Level struct {
	ProductID    uuid.UUID  `json:"product_id"`
	SKU          string     `json:"sku"`
	Name         string     `json:"name"`
	LocationID   uuid.UUID  `json:"location_id"`
	Qty          float64    `json:"qty"`
	ReorderLevel float64    `json:"reorder_level"`
	UpdatedAt    *time.Time `json:"updated_at"` // nil when the product has never had stock
}

// Summary counts stock-tracked products by status, ignoring search filters.
type Summary struct {
	Tracked int `json:"tracked"`
	Low     int `json:"low"` // at or below the reorder level, including out of stock
	Out     int `json:"out"` // zero or less on hand
}

type Movement struct {
	ID          uuid.UUID  `json:"id"`
	ProductID   uuid.UUID  `json:"product_id"`
	ProductName string     `json:"product_name"`
	LocationID  uuid.UUID  `json:"location_id"`
	Type        string     `json:"type"`
	Delta       float64    `json:"delta"`
	QtyAfter    float64    `json:"qty_after"`
	Note        string     `json:"note"`
	ExpiryDate  *string    `json:"expiry_date,omitempty"` // receive only, YYYY-MM-DD
	UserID      *uuid.UUID `json:"user_id"`
	UserName    *string    `json:"user_name"`
	CreatedAt   time.Time  `json:"created_at"`
}

// BatchInput records several movements of one type atomically.
//
// For "receive", each item sets quantity (> 0). For "adjust", each item sets
// exactly one of delta (non-zero, may be negative) or counted (the quantity
// found on the shelf; the delta is worked out from the current level).
type BatchInput struct {
	Type       string      `json:"type"`
	LocationID *uuid.UUID  `json:"location_id"`
	Note       string      `json:"note"`
	Items      []ItemInput `json:"items"`
}

type ItemInput struct {
	ProductID uuid.UUID `json:"product_id"`
	Quantity  *float64  `json:"quantity"`
	Delta     *float64  `json:"delta"`
	Counted   *float64  `json:"counted"`
	// ExpiryDate is when the goods received expire (YYYY-MM-DD; Pro).
	ExpiryDate *string `json:"expiry_date"`
}

// HasExpiry reports whether any item carries an expiry date.
func (in BatchInput) HasExpiry() bool {
	for _, it := range in.Items {
		if it.ExpiryDate != nil {
			return true
		}
	}
	return false
}

func (in *BatchInput) Normalize() error {
	in.Note = strings.TrimSpace(in.Note)
	if len(in.Note) > maxNoteLen {
		return httpx.BadRequest("note is too long (max 500 characters)")
	}
	if in.Type != TypeReceive && in.Type != TypeAdjust {
		return httpx.BadRequest(`type must be "receive" or "adjust"`)
	}
	if len(in.Items) == 0 || len(in.Items) > maxItems {
		return httpx.BadRequest("items must contain between 1 and 200 entries")
	}
	seen := map[uuid.UUID]bool{}
	for i := range in.Items {
		it := &in.Items[i]
		if it.ProductID == uuid.Nil {
			return httpx.BadRequest("every item needs a product_id")
		}
		if seen[it.ProductID] {
			return httpx.BadRequest("each product may appear only once per batch")
		}
		seen[it.ProductID] = true
		for _, q := range []*float64{it.Quantity, it.Delta, it.Counted} {
			if q != nil {
				*q = roundQty(*q)
				if math.IsNaN(*q) || math.Abs(*q) > maxQty {
					return httpx.BadRequest("quantities must be between -1000000000 and 1000000000")
				}
			}
		}
		switch in.Type {
		case TypeReceive:
			if it.Delta != nil || it.Counted != nil {
				return httpx.BadRequest("receive items take quantity, not delta or counted")
			}
			if it.Quantity == nil || *it.Quantity <= 0 {
				return httpx.BadRequest("receive quantity must be greater than 0")
			}
			if it.ExpiryDate != nil {
				if *it.ExpiryDate = strings.TrimSpace(*it.ExpiryDate); *it.ExpiryDate == "" {
					it.ExpiryDate = nil
				} else if _, err := time.Parse("2006-01-02", *it.ExpiryDate); err != nil {
					return httpx.BadRequest("expiry_date must be a date (YYYY-MM-DD)")
				}
			}
		case TypeAdjust:
			if it.Quantity != nil {
				return httpx.BadRequest("adjust items take delta or counted, not quantity")
			}
			if it.ExpiryDate != nil {
				return httpx.BadRequest("only received stock has an expiry date")
			}
			if (it.Delta == nil) == (it.Counted == nil) {
				return httpx.BadRequest("adjust items need exactly one of delta or counted")
			}
			if it.Delta != nil && *it.Delta == 0 {
				return httpx.BadRequest("delta cannot be 0")
			}
			if it.Counted != nil && *it.Counted < 0 {
				return httpx.BadRequest("counted cannot be negative")
			}
		}
	}
	return nil
}

func roundQty(q float64) float64 { return math.Round(q*1000) / 1000 }
