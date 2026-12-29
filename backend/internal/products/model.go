// Package products manages the product catalog and its barcodes.
package products

import (
	"strings"
	"time"
	"unicode"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Product struct {
	ID          uuid.UUID  `json:"id"`
	SKU         string     `json:"sku"`
	Name        string     `json:"name"`
	Description string     `json:"description"`
	CategoryID  *uuid.UUID `json:"category_id"`
	PriceCents  int64      `json:"price_cents"`
	CostCents   int64      `json:"cost_cents"`
	TaxRateBP   int        `json:"tax_rate_bp"`
	TrackStock  bool       `json:"track_stock"`
	Active      bool       `json:"active"`
	// Unit is what it's sold and counted in: one of Units. Quantities in
	// any unit but pcs may have decimals (2.5 m).
	Unit     string   `json:"unit"`
	Barcodes []string `json:"barcodes"`
	// ReorderLevel is the on-hand quantity at or below which stock is low (0 = no threshold).
	ReorderLevel float64 `json:"reorder_level"`
	// StockQty is the on-hand quantity summed across locations.
	StockQty  float64   `json:"stock_qty"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

type CreateInput struct {
	SKU          string     `json:"sku"`
	Name         string     `json:"name"`
	Description  string     `json:"description"`
	CategoryID   *uuid.UUID `json:"category_id"`
	PriceCents   int64      `json:"price_cents"`
	CostCents    int64      `json:"cost_cents"`
	TaxRateBP    int        `json:"tax_rate_bp"`
	TrackStock   *bool      `json:"track_stock"`
	ReorderLevel float64    `json:"reorder_level"`
	Barcodes     []string   `json:"barcodes"`
	Unit         string     `json:"unit"` // empty: pcs
}

// Units are what products are sold and counted in: by the piece, or by
// length, weight or volume.
var Units = []string{"pcs", "m", "cm", "mm", "kg", "g", "l", "ml"}

// normalizeUnit checks a unit, empty meaning pcs.
func normalizeUnit(u string) (string, error) {
	u = strings.ToLower(strings.TrimSpace(u))
	if u == "" {
		return "pcs", nil
	}
	for _, ok := range Units {
		if u == ok {
			return u, nil
		}
	}
	return "", httpx.BadRequest("unit must be one of " + strings.Join(Units, ", "))
}

func (in *CreateInput) Normalize() error {
	in.SKU = strings.TrimSpace(in.SKU)
	in.Name = strings.TrimSpace(in.Name)
	if in.SKU == "" {
		return httpx.BadRequest("sku is required")
	}
	if in.Name == "" {
		return httpx.BadRequest("name is required")
	}
	if err := validateMoney(in.PriceCents, in.CostCents, in.TaxRateBP); err != nil {
		return err
	}
	if err := validateReorderLevel(in.ReorderLevel); err != nil {
		return err
	}
	unit, err := normalizeUnit(in.Unit)
	if err != nil {
		return err
	}
	in.Unit = unit
	if in.TrackStock == nil {
		t := true
		in.TrackStock = &t
	}
	seen := map[string]bool{}
	codes := make([]string, 0, len(in.Barcodes))
	for _, raw := range in.Barcodes {
		code, err := NormalizeBarcode(raw)
		if err != nil {
			return err
		}
		if !seen[code] {
			seen[code] = true
			codes = append(codes, code)
		}
	}
	in.Barcodes = codes
	return nil
}

// UpdateInput is a partial update; nil fields are left unchanged.
type UpdateInput struct {
	SKU          *string    `json:"sku"`
	Name         *string    `json:"name"`
	Description  *string    `json:"description"`
	CategoryID   *uuid.UUID `json:"category_id"`
	PriceCents   *int64     `json:"price_cents"`
	CostCents    *int64     `json:"cost_cents"`
	TaxRateBP    *int       `json:"tax_rate_bp"`
	TrackStock   *bool      `json:"track_stock"`
	Active       *bool      `json:"active"`
	ReorderLevel *float64   `json:"reorder_level"`
	Unit         *string    `json:"unit"`
}

func (in *UpdateInput) Normalize() error {
	for _, f := range []**string{&in.SKU, &in.Name} {
		if *f != nil {
			v := strings.TrimSpace(**f)
			if v == "" {
				return httpx.BadRequest("sku and name cannot be empty")
			}
			*f = &v
		}
	}
	var price, cost int64
	var tax int
	if in.PriceCents != nil {
		price = *in.PriceCents
	}
	if in.CostCents != nil {
		cost = *in.CostCents
	}
	if in.TaxRateBP != nil {
		tax = *in.TaxRateBP
	}
	if in.ReorderLevel != nil {
		if err := validateReorderLevel(*in.ReorderLevel); err != nil {
			return err
		}
	}
	if in.Unit != nil {
		unit, err := normalizeUnit(*in.Unit)
		if err != nil {
			return err
		}
		in.Unit = &unit
	}
	return validateMoney(price, cost, tax)
}

func validateReorderLevel(v float64) error {
	if v < 0 || v > 1e9 {
		return httpx.BadRequest("reorder_level must be between 0 and 1000000000")
	}
	return nil
}

func validateMoney(price, cost int64, taxBP int) error {
	if price < 0 || cost < 0 {
		return httpx.BadRequest("price_cents and cost_cents must be >= 0")
	}
	if taxBP < 0 || taxBP > 10000 {
		return httpx.BadRequest("tax_rate_bp must be between 0 and 10000")
	}
	return nil
}

const maxBarcodeLen = 64

// NormalizeBarcode trims a scanned code and rejects empty, overlong or
// non-printable values. Scanners often append whitespace or control characters.
func NormalizeBarcode(raw string) (string, error) {
	code := strings.TrimFunc(raw, func(r rune) bool { return unicode.IsSpace(r) || unicode.IsControl(r) })
	if code == "" {
		return "", httpx.BadRequest("barcode cannot be empty")
	}
	if len(code) > maxBarcodeLen {
		return "", httpx.BadRequest("barcode is too long")
	}
	for _, r := range code {
		if !unicode.IsPrint(r) || unicode.IsSpace(r) {
			return "", httpx.BadRequest("barcode contains invalid characters")
		}
	}
	return code, nil
}
