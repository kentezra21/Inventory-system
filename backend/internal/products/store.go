package products

import (
	"context"
	"errors"
	"fmt"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Store struct {
	pool *pgxpool.Pool
}

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

const productColumns = `
       p.id, p.sku, p.name, p.description, p.category_id, p.price_cents, p.cost_cents,
       p.tax_rate_bp, p.track_stock, p.active, p.created_at, p.updated_at, p.unit,
       COALESCE(array_agg(b.barcode ORDER BY b.barcode) FILTER (WHERE b.barcode IS NOT NULL), '{}'),
       p.reorder_level::float8,
       (SELECT COALESCE(sum(s.qty), 0) FROM stock_levels s WHERE s.product_id = p.id)::float8`

const fromProduct = `
FROM products p
LEFT JOIN product_barcodes b ON b.product_id = p.id`

const selectProduct = `SELECT` + productColumns + fromProduct + `
WHERE p.deleted_at IS NULL`

const groupProduct = ` GROUP BY p.id`

// scanProduct reads productColumns, then any extra columns into extra.
func scanProduct(row pgx.Row, extra ...any) (Product, error) {
	var p Product
	err := row.Scan(append([]any{&p.ID, &p.SKU, &p.Name, &p.Description, &p.CategoryID, &p.PriceCents,
		&p.CostCents, &p.TaxRateBP, &p.TrackStock, &p.Active, &p.CreatedAt, &p.UpdatedAt, &p.Unit, &p.Barcodes,
		&p.ReorderLevel, &p.StockQty}, extra...)...)
	if errors.Is(err, pgx.ErrNoRows) {
		return p, httpx.NotFound("product not found")
	}
	return p, err
}

type ListParams struct {
	Query  string
	Limit  int
	Offset int
}

// List searches by name (contains, with name-prefix matches first so typing the
// first few letters finds the product), exact SKU or exact barcode.
func (s *Store) List(ctx context.Context, lp ListParams) ([]Product, error) {
	rows, err := s.pool.Query(ctx, selectProduct+`
		AND ($1 = '' OR lower(p.name) LIKE '%' || lower($1) || '%' OR lower(p.sku) = lower($1)
		     OR EXISTS (SELECT 1 FROM product_barcodes x WHERE x.product_id = p.id AND x.barcode = $1))`+
		groupProduct+`
		ORDER BY ($1 <> '' AND lower(p.name) LIKE lower($1) || '%') DESC, lower(p.name)
		LIMIT $2 OFFSET $3`,
		lp.Query, lp.Limit, lp.Offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Product{}
	for rows.Next() {
		p, err := scanProduct(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

func (s *Store) Get(ctx context.Context, id uuid.UUID) (Product, error) {
	return scanProduct(s.pool.QueryRow(ctx, selectProduct+` AND p.id = $1`+groupProduct, id))
}

// ByBarcode resolves a scanned barcode to its product. Both the Inventory and
// POS apps go through this lookup, which is what links their scans.
func (s *Store) ByBarcode(ctx context.Context, code string) (Product, error) {
	return scanProduct(s.pool.QueryRow(ctx, selectProduct+`
		AND p.id = (SELECT product_id FROM product_barcodes WHERE barcode = $1)`+groupProduct, code))
}

func (s *Store) Create(ctx context.Context, in CreateInput) (Product, error) {
	var id uuid.UUID
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx,
			`INSERT INTO products (sku, name, description, category_id, price_cents, cost_cents, tax_rate_bp, track_stock,
			                       reorder_level, unit)
			 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING id`,
			in.SKU, in.Name, in.Description, in.CategoryID, in.PriceCents, in.CostCents, in.TaxRateBP, *in.TrackStock,
			in.ReorderLevel, in.Unit,
		).Scan(&id)
		if err != nil {
			return mapWriteError(err)
		}
		for _, code := range in.Barcodes {
			if _, err := tx.Exec(ctx,
				`INSERT INTO product_barcodes (barcode, product_id) VALUES ($1, $2)`, code, id); err != nil {
				return mapWriteError(err)
			}
		}
		return nil
	})
	if err != nil {
		return Product{}, err
	}
	return s.Get(ctx, id)
}

func (s *Store) Update(ctx context.Context, id uuid.UUID, in UpdateInput) (Product, error) {
	tag, err := s.pool.Exec(ctx,
		`UPDATE products SET
			sku         = COALESCE($2, sku),
			name        = COALESCE($3, name),
			description = COALESCE($4, description),
			category_id = COALESCE($5, category_id),
			price_cents = COALESCE($6, price_cents),
			cost_cents  = COALESCE($7, cost_cents),
			tax_rate_bp = COALESCE($8, tax_rate_bp),
			track_stock = COALESCE($9, track_stock),
			active      = COALESCE($10, active),
			reorder_level = COALESCE($11, reorder_level),
			unit        = COALESCE($12, unit)
		 WHERE id = $1 AND deleted_at IS NULL`,
		id, in.SKU, in.Name, in.Description, in.CategoryID, in.PriceCents, in.CostCents,
		in.TaxRateBP, in.TrackStock, in.Active, in.ReorderLevel, in.Unit)
	if err != nil {
		return Product{}, mapWriteError(err)
	}
	if tag.RowsAffected() == 0 {
		return Product{}, httpx.NotFound("product not found")
	}
	return s.Get(ctx, id)
}

func (s *Store) AddBarcode(ctx context.Context, id uuid.UUID, code string) (Product, error) {
	_, err := s.pool.Exec(ctx,
		`INSERT INTO product_barcodes (barcode, product_id)
		 SELECT $1, id FROM products WHERE id = $2 AND deleted_at IS NULL`, code, id)
	if err != nil {
		return Product{}, mapWriteError(err)
	}
	return s.Get(ctx, id)
}

func (s *Store) RemoveBarcode(ctx context.Context, id uuid.UUID, code string) (Product, error) {
	tag, err := s.pool.Exec(ctx,
		`DELETE FROM product_barcodes WHERE barcode = $1 AND product_id = $2`, code, id)
	if err != nil {
		return Product{}, err
	}
	if tag.RowsAffected() == 0 {
		return Product{}, httpx.NotFound("barcode not found on this product")
	}
	return s.Get(ctx, id)
}

func mapWriteError(err error) error {
	if constraint, ok := db.IsUniqueViolation(err); ok {
		switch constraint {
		case "products_sku_key":
			return httpx.Conflict("a product with this SKU already exists")
		case "product_barcodes_pkey":
			return httpx.Conflict("this barcode is already assigned to a product")
		}
		return httpx.Conflict(fmt.Sprintf("duplicate value (%s)", constraint))
	}
	if db.IsForeignKeyViolation(err) {
		return httpx.BadRequest("category_id does not exist")
	}
	return err
}
