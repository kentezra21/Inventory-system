package inventory

import (
	"cmp"
	"context"
	"errors"
	"slices"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Store struct {
	pool   *pgxpool.Pool
	events events.Publisher
}

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// WithEvents makes the store announce stock that a movement leaves running
// low on the live event stream.
func (s *Store) WithEvents(p events.Publisher) *Store {
	s.events = p
	return s
}

func (s *Store) Locations(ctx context.Context) ([]Location, error) {
	rows, err := s.pool.Query(ctx, `SELECT id, name, kind FROM locations WHERE active ORDER BY created_at, name`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (Location, error) {
		var l Location
		return l, row.Scan(&l.ID, &l.Name, &l.Kind)
	})
}

// resolveLocation returns id if it names an active location, or the default
// (first active) location when id is nil.
func resolveLocation(ctx context.Context, q pgx.Tx, id *uuid.UUID) (uuid.UUID, error) {
	var out uuid.UUID
	var err error
	if id == nil {
		err = q.QueryRow(ctx, `SELECT id FROM locations WHERE active ORDER BY created_at, name LIMIT 1`).Scan(&out)
	} else {
		err = q.QueryRow(ctx, `SELECT id FROM locations WHERE id = $1 AND active`, *id).Scan(&out)
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return out, httpx.BadRequest("location not found")
	}
	return out, err
}

// Record applies a batch of movements in one transaction and returns them
// with the resulting on-hand quantities.
func (s *Store) Record(ctx context.Context, userID uuid.UUID, in BatchInput) ([]Movement, error) {
	// Lock rows in a stable order so concurrent batches can't deadlock.
	items := slices.Clone(in.Items)
	slices.SortFunc(items, func(a, b ItemInput) int { return cmp.Compare(a.ProductID.String(), b.ProductID.String()) })

	var (
		out []Movement
		low []events.Stock
	)
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		loc, err := resolveLocation(ctx, tx, in.LocationID)
		if err != nil {
			return err
		}
		var userName *string
		if err := tx.QueryRow(ctx, `SELECT name FROM users WHERE id = $1`, userID).Scan(&userName); err != nil &&
			!errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		for _, it := range items {
			m, reorder, err := recordOne(ctx, tx, loc, userID, in.Type, in.Note, it)
			if err != nil {
				return err
			}
			if status, news := events.BecameLow(m.QtyAfter-m.Delta, m.QtyAfter, reorder); news {
				low = append(low, events.Stock{
					ProductID: m.ProductID, Name: m.ProductName, Qty: m.QtyAfter, ReorderLevel: reorder, Status: status,
				})
			}
			m.UserName = userName
			out = append(out, m)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if s.events != nil {
		for _, st := range low {
			s.events.Publish(ctx, events.StockLow, st)
		}
	}
	// Return in the caller's order.
	order := map[uuid.UUID]int{}
	for i, it := range in.Items {
		order[it.ProductID] = i
	}
	slices.SortFunc(out, func(a, b Movement) int { return cmp.Compare(order[a.ProductID], order[b.ProductID]) })
	return out, nil
}

// recordOne applies one movement and returns it with the product's reorder level.
func recordOne(ctx context.Context, tx pgx.Tx, loc, userID uuid.UUID, typ, note string, it ItemInput) (Movement, float64, error) {
	m := Movement{ProductID: it.ProductID, LocationID: loc, Type: typ, Note: note, UserID: &userID, ExpiryDate: it.ExpiryDate}
	var (
		trackStock bool
		reorder    float64
	)
	err := tx.QueryRow(ctx,
		`SELECT name, track_stock, reorder_level::float8 FROM products WHERE id = $1 AND deleted_at IS NULL FOR SHARE`,
		it.ProductID,
	).Scan(&m.ProductName, &trackStock, &reorder)
	if errors.Is(err, pgx.ErrNoRows) {
		return m, 0, httpx.BadRequest("product " + it.ProductID.String() + " not found")
	}
	if err != nil {
		return m, 0, err
	}
	if !trackStock {
		return m, 0, httpx.BadRequest(m.ProductName + " does not track stock")
	}

	if _, err := tx.Exec(ctx,
		`INSERT INTO stock_levels (product_id, location_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`,
		it.ProductID, loc); err != nil {
		return m, 0, err
	}
	var current float64
	if err := tx.QueryRow(ctx,
		`SELECT qty::float8 FROM stock_levels WHERE product_id = $1 AND location_id = $2 FOR UPDATE`,
		it.ProductID, loc).Scan(&current); err != nil {
		return m, 0, err
	}

	switch {
	case it.Quantity != nil:
		m.Delta = *it.Quantity
	case it.Delta != nil:
		m.Delta = *it.Delta
	default:
		m.Delta = roundQty(*it.Counted - current)
	}
	m.QtyAfter = roundQty(current + m.Delta)
	if m.QtyAfter < 0 {
		return m, 0, httpx.BadRequest("this would leave " + m.ProductName + " with negative stock")
	}

	// A count that matches the shelf still gets a zero-delta row, as an audit trail.
	if err := tx.QueryRow(ctx,
		`INSERT INTO stock_movements (product_id, location_id, delta, type, note, user_id, expiry_date)
		 VALUES ($1, $2, $3, $4, $5, $6, $7::date) RETURNING id, created_at`,
		it.ProductID, loc, m.Delta, typ, note, userID, it.ExpiryDate).Scan(&m.ID, &m.CreatedAt); err != nil {
		return m, 0, err
	}
	_, err = tx.Exec(ctx,
		`UPDATE stock_levels SET qty = qty + $3, updated_at = now() WHERE product_id = $1 AND location_id = $2`,
		it.ProductID, loc, m.Delta)
	return m, reorder, err
}

type LevelParams struct {
	LocationID *uuid.UUID
	Query      string
	Status     string // "", "low" or "out"
	Limit      int
	Offset     int
}

// Levels lists stock-tracked, active products with their on-hand quantity at
// one location, plus status counts for that location.
func (s *Store) Levels(ctx context.Context, lp LevelParams) ([]Level, Summary, uuid.UUID, error) {
	var (
		items []Level
		sum   Summary
		loc   uuid.UUID
	)
	err := pgx.BeginTxFunc(ctx, s.pool, pgx.TxOptions{AccessMode: pgx.ReadOnly}, func(tx pgx.Tx) error {
		var err error
		if loc, err = resolveLocation(ctx, tx, lp.LocationID); err != nil {
			return err
		}
		const base = `
			FROM products p
			LEFT JOIN stock_levels s ON s.product_id = p.id AND s.location_id = $1
			WHERE p.deleted_at IS NULL AND p.active AND p.track_stock`
		if err := tx.QueryRow(ctx, `
			SELECT count(*),
			       count(*) FILTER (WHERE COALESCE(s.qty, 0) <= 0 OR COALESCE(s.qty, 0) <= p.reorder_level),
			       count(*) FILTER (WHERE COALESCE(s.qty, 0) <= 0)`+base, loc,
		).Scan(&sum.Tracked, &sum.Low, &sum.Out); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `
			SELECT p.id, p.sku, p.name, COALESCE(s.qty, 0)::float8, p.reorder_level::float8, s.updated_at`+base+`
			  AND ($2 = '' OR lower(p.name) LIKE '%' || lower($2) || '%' OR lower(p.sku) = lower($2)
			       OR EXISTS (SELECT 1 FROM product_barcodes x WHERE x.product_id = p.id AND x.barcode = $2))
			  AND ($3 = ''
			       OR ($3 = 'out' AND COALESCE(s.qty, 0) <= 0)
			       OR ($3 = 'low' AND (COALESCE(s.qty, 0) <= 0 OR COALESCE(s.qty, 0) <= p.reorder_level)))
			ORDER BY lower(p.name)
			LIMIT $4 OFFSET $5`,
			loc, lp.Query, lp.Status, lp.Limit, lp.Offset)
		if err != nil {
			return err
		}
		items, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (Level, error) {
			l := Level{LocationID: loc}
			return l, row.Scan(&l.ProductID, &l.SKU, &l.Name, &l.Qty, &l.ReorderLevel, &l.UpdatedAt)
		})
		return err
	})
	if items == nil {
		items = []Level{}
	}
	return items, sum, loc, err
}

type MovementParams struct {
	ProductID *uuid.UUID
	Limit     int
}

// Movements lists the newest movements first. qty_after is a running total
// over the ledger, which is the only way stock_levels changes.
func (s *Store) Movements(ctx context.Context, mp MovementParams) ([]Movement, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT * FROM (
			SELECT m.id, m.product_id, p.name, m.location_id, m.type::text, m.delta::float8,
			       (sum(m.delta) OVER (PARTITION BY m.product_id, m.location_id ORDER BY m.created_at, m.id))::float8,
			       m.note, m.user_id, u.name, m.created_at, to_char(m.expiry_date, 'YYYY-MM-DD')
			FROM stock_movements m
			JOIN products p ON p.id = m.product_id
			LEFT JOIN users u ON u.id = m.user_id
			WHERE $1::uuid IS NULL OR m.product_id = $1
		) x
		ORDER BY x.created_at DESC, x.id DESC
		LIMIT $2`, mp.ProductID, mp.Limit)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Movement, error) {
		var m Movement
		return m, row.Scan(&m.ID, &m.ProductID, &m.ProductName, &m.LocationID, &m.Type, &m.Delta,
			&m.QtyAfter, &m.Note, &m.UserID, &m.UserName, &m.CreatedAt, &m.ExpiryDate)
	})
	if items == nil {
		items = []Movement{}
	}
	return items, err
}
