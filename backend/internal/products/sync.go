package products

import (
	"context"
	"encoding/base64"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// settleDelay keeps the catalog feed a few seconds behind the clock. A row's
// updated_at is its transaction's start time, so a write that commits late can
// carry a timestamp older than rows already handed out; waiting until such
// writes have committed stops the cursor from skipping past them.
var settleDelay = 5 * time.Second

// Cursor marks a position in the catalog feed: the last (updated_at, id) a
// terminal has seen. The zero cursor starts from the beginning.
type Cursor struct {
	UpdatedAt time.Time
	ID        uuid.UUID
}

func (c Cursor) IsZero() bool { return c.UpdatedAt.IsZero() }

func (c Cursor) String() string {
	if c.IsZero() {
		return ""
	}
	return base64.RawURLEncoding.EncodeToString([]byte(c.UpdatedAt.UTC().Format(time.RFC3339Nano) + "|" + c.ID.String()))
}

func ParseCursor(raw string) (Cursor, error) {
	if raw == "" {
		return Cursor{}, nil
	}
	bad := httpx.BadRequest("invalid cursor")
	b, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return Cursor{}, bad
	}
	ts, id, ok := strings.Cut(string(b), "|")
	if !ok {
		return Cursor{}, bad
	}
	var c Cursor
	if c.UpdatedAt, err = time.Parse(time.RFC3339Nano, ts); err != nil {
		return Cursor{}, bad
	}
	if c.ID, err = uuid.Parse(id); err != nil {
		return Cursor{}, bad
	}
	return c, nil
}

// CatalogItem is a product as the POS stores it. Deleted products are sent
// once so terminals drop them too.
type CatalogItem struct {
	Product
	Deleted bool `json:"deleted"`
}

type CatalogPage struct {
	Items      []CatalogItem `json:"items"`
	NextCursor string        `json:"next_cursor"`
	HasMore    bool          `json:"has_more"`
}

// Changes returns products changed after the cursor, oldest first. Barcode
// edits bump the product's updated_at, so they show up here too. A first
// sync (zero cursor) skips products that were already deleted.
func (s *Store) Changes(ctx context.Context, since Cursor, limit int) (CatalogPage, error) {
	rows, err := s.pool.Query(ctx, `SELECT`+productColumns+`, p.deleted_at IS NOT NULL`+fromProduct+`
		WHERE (p.updated_at, p.id) > ($1, $2)
		  AND p.updated_at <= now() - make_interval(secs => $3)
		  AND ($4 OR p.deleted_at IS NULL)`+groupProduct+`
		ORDER BY p.updated_at, p.id
		LIMIT $5`,
		since.UpdatedAt, since.ID, settleDelay.Seconds(), !since.IsZero(), limit+1)
	if err != nil {
		return CatalogPage{}, err
	}
	defer rows.Close()
	page := CatalogPage{Items: []CatalogItem{}}
	for rows.Next() {
		var it CatalogItem
		if it.Product, err = scanProduct(rows, &it.Deleted); err != nil {
			return CatalogPage{}, err
		}
		page.Items = append(page.Items, it)
	}
	if err := rows.Err(); err != nil {
		return CatalogPage{}, err
	}
	if len(page.Items) > limit {
		page.Items = page.Items[:limit]
		page.HasMore = true
	}
	next := since
	if n := len(page.Items); n > 0 {
		next = Cursor{UpdatedAt: page.Items[n-1].UpdatedAt, ID: page.Items[n-1].ID}
	}
	page.NextCursor = next.String()
	return page, nil
}

type StockQty struct {
	ProductID uuid.UUID `json:"product_id"`
	Qty       float64   `json:"qty"`
}

// StockSnapshot returns on-hand stock per product, summed across locations.
// Stock moves don't touch products.updated_at, so terminals refresh it
// separately from the catalog feed.
func (s *Store) StockSnapshot(ctx context.Context) ([]StockQty, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT s.product_id, sum(s.qty)::float8
		FROM stock_levels s JOIN products p ON p.id = s.product_id
		WHERE p.deleted_at IS NULL AND p.track_stock
		GROUP BY s.product_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []StockQty{}
	for rows.Next() {
		var q StockQty
		if err := rows.Scan(&q.ProductID, &q.Qty); err != nil {
			return nil, err
		}
		out = append(out, q)
	}
	return out, rows.Err()
}
