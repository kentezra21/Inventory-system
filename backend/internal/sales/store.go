package sales

import (
	"cmp"
	"context"
	"errors"
	"fmt"
	"math"
	"slices"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Store struct {
	pool   *pgxpool.Pool
	events events.Publisher
}

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// WithEvents makes the store announce new sales, and the stock they leave
// running low, on the live event stream.
func (s *Store) WithEvents(p events.Publisher) *Store {
	s.events = p
	return s
}

// Create records a sale, its payments and the stock it takes off the shelf,
// all in one transaction. Retrying with the same client_sale_id returns the
// sale already recorded (Duplicate = true) instead of selling twice.
func (s *Store) Create(ctx context.Context, cashierID uuid.UUID, in CreateInput) (Sale, error) {
	if existing, err := s.byClientID(ctx, in.ClientSaleID); err == nil {
		existing.Duplicate = true
		return existing, nil
	} else if !errors.Is(err, pgx.ErrNoRows) {
		return Sale{}, err
	}

	var (
		saleID uuid.UUID
		change int64
		after  []StockQty
		low    []events.Stock
	)
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		loc, err := resolveLocation(ctx, tx, in.LocationID)
		if err != nil {
			return err
		}
		lines, err := priceLines(ctx, tx, in.Items, in.Offline)
		if err != nil {
			return err
		}
		gross, total, tax := totals(lines, in.DiscountCents)
		if in.DiscountCents > gross {
			return httpx.BadRequest("the discount is larger than the sale")
		}
		var (
			payments    []Payment
			needsReview bool
		)
		if in.Offline {
			payments, change, needsReview = settleOffline(in.Payments, total)
		} else if payments, change, err = settle(in.Payments, total); err != nil {
			return err
		}

		var receiptNo int64
		if err := tx.QueryRow(ctx,
			`INSERT INTO sales (client_sale_id, location_id, cashier_id, subtotal_cents, tax_cents, total_cents,
			                    discount_cents, created_at, customer_name, customer_phone)
			 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING id, receipt_no`,
			in.ClientSaleID, loc, cashierID, total-tax, tax, total, in.DiscountCents, *in.CreatedAt,
			in.CustomerName, in.CustomerPhone,
		).Scan(&saleID, &receiptNo); err != nil {
			return err
		}
		for _, l := range lines {
			if _, err := tx.Exec(ctx,
				`INSERT INTO sale_items (sale_id, product_id, name, qty, unit_price_cents, unit_cost_cents, tax_rate_bp,
				                         line_total_cents, unit)
				 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
				saleID, l.ProductID, l.Name, l.Qty, l.UnitPriceCents, l.costCents, l.TaxRateBP, l.LineTotalCents, l.Unit,
			); err != nil {
				return err
			}
		}
		for _, p := range payments {
			if _, err := tx.Exec(ctx,
				`INSERT INTO payments (sale_id, method, amount_cents, reference) VALUES ($1, $2, $3, $4)`,
				saleID, p.Method, p.AmountCents, p.Reference); err != nil {
				return err
			}
		}

		note := fmt.Sprintf("Receipt #%d", receiptNo)
		stockLines := slices.Clone(lines)
		sortByProduct(stockLines)
		for _, l := range stockLines {
			if !l.trackStock {
				continue
			}
			qty, reorder, err := deductStock(ctx, tx, l, loc, saleID, cashierID, note)
			if err != nil {
				return err
			}
			if qty < 0 {
				needsReview = true
			}
			after = append(after, StockQty{ProductID: l.ProductID, Qty: qty, ReorderLevel: reorder})
			if status, news := events.BecameLow(qty+l.Qty, qty, reorder); news {
				low = append(low, events.Stock{
					ProductID: l.ProductID, Name: l.Name, Qty: qty, ReorderLevel: reorder, Status: status,
				})
			}
		}
		if needsReview {
			_, err = tx.Exec(ctx, `UPDATE sales SET needs_review = true WHERE id = $1`, saleID)
		}
		return err
	})
	if _, unique := db.IsUniqueViolation(err); unique {
		// Another request with the same client_sale_id won the race.
		existing, getErr := s.byClientID(ctx, in.ClientSaleID)
		existing.Duplicate = true
		return existing, getErr
	}
	if err != nil {
		return Sale{}, err
	}
	sale, err := s.Get(ctx, saleID)
	sale.ChangeCents = &change
	sale.StockAfter = after
	if err == nil && s.events != nil {
		s.events.Publish(ctx, events.SaleCreated, events.Sale{
			SaleID: sale.ID, ReceiptNo: sale.ReceiptNo, LocationID: sale.LocationID, CashierID: sale.CashierID,
			CashierName: sale.CashierName, TotalCents: sale.TotalCents, ItemCount: sale.ItemCount, Offline: in.Offline,
			CreatedAt: sale.CreatedAt,
		})
		for _, st := range low {
			s.events.Publish(ctx, events.StockLow, st)
		}
	}
	return sale, err
}

func resolveLocation(ctx context.Context, tx pgx.Tx, id *uuid.UUID) (uuid.UUID, error) {
	var out uuid.UUID
	var err error
	if id == nil {
		err = tx.QueryRow(ctx, `SELECT id FROM locations WHERE active ORDER BY created_at, name LIMIT 1`).Scan(&out)
	} else {
		err = tx.QueryRow(ctx, `SELECT id FROM locations WHERE id = $1 AND active`, *id).Scan(&out)
	}
	if errors.Is(err, pgx.ErrNoRows) {
		return out, httpx.BadRequest("location not found")
	}
	return out, err
}

// priceLines prices each item from the catalog as it is right now. Offline
// sales keep their snapshot prices and may include products that have since
// been deactivated or deleted.
func priceLines(ctx context.Context, tx pgx.Tx, items []ItemInput, offline bool) ([]pricedLine, error) {
	ids := make([]uuid.UUID, len(items))
	for i, it := range items {
		ids[i] = it.ProductID
	}
	rows, err := tx.Query(ctx,
		`SELECT id, name, price_cents, cost_cents, tax_rate_bp, track_stock, active, unit
		 FROM products WHERE id = ANY($1) AND ($2 OR deleted_at IS NULL)`, ids, offline)
	if err != nil {
		return nil, err
	}
	type row struct {
		name, unit         string
		price, cost        int64
		tax                int
		trackStock, active bool
	}
	found := map[uuid.UUID]row{}
	for rows.Next() {
		var id uuid.UUID
		var r row
		if err := rows.Scan(&id, &r.name, &r.price, &r.cost, &r.tax, &r.trackStock, &r.active, &r.unit); err != nil {
			rows.Close()
			return nil, err
		}
		found[id] = r
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	lines := make([]pricedLine, 0, len(items))
	for _, it := range items {
		r, ok := found[it.ProductID]
		if !ok {
			return nil, httpx.BadRequest("product " + it.ProductID.String() + " not found")
		}
		if !r.active && !offline {
			return nil, httpx.BadRequest(r.name + " is not for sale")
		}
		if offline {
			if it.UnitPriceCents != nil {
				r.price = *it.UnitPriceCents
			}
			if it.TaxRateBP != nil {
				r.tax = *it.TaxRateBP
			}
			if it.Name != "" {
				r.name = it.Name
			}
		}
		lines = append(lines, pricedLine{
			Item: Item{
				ProductID:      it.ProductID,
				Name:           r.name,
				Qty:            it.Qty,
				Unit:           r.unit,
				UnitPriceCents: r.price,
				TaxRateBP:      r.tax,
				LineTotalCents: int64(math.Round(float64(r.price) * it.Qty)),
			},
			trackStock: r.trackStock,
			costCents:  r.cost,
		})
	}
	return lines, nil
}

// deductStock writes the sale's stock movement and returns what's left. Stock
// may go negative (the goods were physically there); the caller flags the sale.
func deductStock(ctx context.Context, tx pgx.Tx, l pricedLine, loc, saleID, userID uuid.UUID, note string) (float64, float64, error) {
	if _, err := tx.Exec(ctx,
		`INSERT INTO stock_levels (product_id, location_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`,
		l.ProductID, loc); err != nil {
		return 0, 0, err
	}
	var qty, reorder float64
	if err := tx.QueryRow(ctx,
		`SELECT s.qty::float8, p.reorder_level::float8
		 FROM stock_levels s JOIN products p ON p.id = s.product_id
		 WHERE s.product_id = $1 AND s.location_id = $2 FOR UPDATE OF s`,
		l.ProductID, loc).Scan(&qty, &reorder); err != nil {
		return 0, 0, err
	}
	if _, err := tx.Exec(ctx,
		`INSERT INTO stock_movements (product_id, location_id, delta, type, ref_type, ref_id, note, user_id)
		 VALUES ($1, $2, $3, 'sale', 'sale', $4, $5, $6)`,
		l.ProductID, loc, -l.Qty, saleID, note, userID); err != nil {
		return 0, 0, err
	}
	if _, err := tx.Exec(ctx,
		`UPDATE stock_levels SET qty = qty - $3, updated_at = now() WHERE product_id = $1 AND location_id = $2`,
		l.ProductID, loc, l.Qty); err != nil {
		return 0, 0, err
	}
	return math.Round((qty-l.Qty)*1000) / 1000, reorder, nil
}

const selectSale = `
SELECT s.id, s.client_sale_id, s.receipt_no, s.location_id, s.cashier_id, u.name, s.subtotal_cents, s.tax_cents,
       s.discount_cents, s.total_cents, s.status::text, s.needs_review, s.created_at,
       COALESCE((SELECT sum(qty) FROM sale_items i WHERE i.sale_id = s.id), 0)::float8,
       s.customer_name, s.customer_phone,
       COALESCE((SELECT sum(amount_cents) FROM payments p WHERE p.sale_id = s.id AND p.method = 'credit'), 0)::bigint,
       COALESCE((SELECT sum(amount_cents) FROM credit_payments c WHERE c.sale_id = s.id), 0)::bigint
FROM sales s JOIN users u ON u.id = s.cashier_id`

func scanSale(row pgx.Row) (Sale, error) {
	var x Sale
	err := row.Scan(&x.ID, &x.ClientSaleID, &x.ReceiptNo, &x.LocationID, &x.CashierID, &x.CashierName,
		&x.SubtotalCents, &x.TaxCents, &x.DiscountCents, &x.TotalCents, &x.Status, &x.NeedsReview, &x.CreatedAt,
		&x.ItemCount, &x.CustomerName, &x.CustomerPhone, &x.CreditCents, &x.RepaidCents)
	x.BalanceCents = max(0, x.CreditCents-x.RepaidCents)
	x.PaymentStatus = paymentStatus(x.TotalCents, x.CreditCents, x.RepaidCents)
	return x, err
}

func (s *Store) byClientID(ctx context.Context, clientID uuid.UUID) (Sale, error) {
	var id uuid.UUID
	if err := s.pool.QueryRow(ctx, `SELECT id FROM sales WHERE client_sale_id = $1`, clientID).Scan(&id); err != nil {
		return Sale{}, err
	}
	return s.Get(ctx, id)
}

// Get loads one sale with its lines and payments.
func (s *Store) Get(ctx context.Context, id uuid.UUID) (Sale, error) {
	x, err := scanSale(s.pool.QueryRow(ctx, selectSale+` WHERE s.id = $1`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return x, httpx.NotFound("sale not found")
	}
	if err != nil {
		return x, err
	}
	rows, err := s.pool.Query(ctx,
		`SELECT product_id, name, qty::float8, unit, unit_price_cents, tax_rate_bp, line_total_cents
		 FROM sale_items WHERE sale_id = $1 ORDER BY name`, id)
	if err != nil {
		return x, err
	}
	if x.Items, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Item, error) {
		var it Item
		return it, r.Scan(&it.ProductID, &it.Name, &it.Qty, &it.Unit, &it.UnitPriceCents, &it.TaxRateBP, &it.LineTotalCents)
	}); err != nil {
		return x, err
	}
	rows, err = s.pool.Query(ctx,
		`SELECT method::text, amount_cents, reference FROM payments WHERE sale_id = $1 ORDER BY created_at`, id)
	if err != nil {
		return x, err
	}
	x.Payments, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Payment, error) {
		var p Payment
		return p, r.Scan(&p.Method, &p.AmountCents, &p.Reference)
	})
	if err != nil || x.CreditCents == 0 {
		return x, err
	}
	x.CreditPayments, err = s.creditPayments(ctx, id)
	return x, err
}

// Range filters sales by time and, optionally, cashier.
// Range selects completed sales by time, and optionally by cashier and
// location. Nil filters match everything.
type Range struct {
	From, To   time.Time
	CashierID  *uuid.UUID
	LocationID *uuid.UUID
}

// filter is the SQL for a Range over the aliased sales table `s`, using
// placeholders $1..$4 (from, to, cashier_id, location_id).
const filter = `s.created_at >= $1 AND s.created_at < $2
		  AND ($3::uuid IS NULL OR s.cashier_id = $3) AND ($4::uuid IS NULL OR s.location_id = $4)`

// args are the four placeholder values that go with filter.
func (r Range) args() []any { return []any{r.From, r.To, r.CashierID, r.LocationID} }

// List returns sale headers (without lines), newest first.
func (s *Store) List(ctx context.Context, r Range, limit int) ([]Sale, error) {
	return s.Search(ctx, r, "", limit, 0)
}

// Search lists sale headers like List, matching `q` against the receipt
// number, the customer's phone or name, and the cashier's name.
func (s *Store) Search(ctx context.Context, r Range, q string, limit, offset int) ([]Sale, error) {
	q = strings.TrimPrefix(strings.TrimSpace(q), "#")
	phone := NormalizePhone(q)
	rows, err := s.pool.Query(ctx, selectSale+`
		WHERE `+filter+`
		  AND ($6 = '' OR s.receipt_no::text = $6 OR s.customer_name ILIKE '%' || $6 || '%'
		       OR u.name ILIKE '%' || $6 || '%' OR ($8 <> '' AND s.customer_phone LIKE '%' || $8 || '%'))
		ORDER BY s.created_at DESC, s.receipt_no DESC LIMIT $5 OFFSET $7`,
		append(r.args(), limit, q, offset, phone)...)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Sale, error) {
		x, err := scanSale(row)
		x.Items, x.Payments = []Item{}, []Payment{}
		return x, err
	})
	if items == nil {
		items = []Sale{}
	}
	return items, err
}

type MethodTotal struct {
	Method      string `json:"method"`
	AmountCents int64  `json:"amount_cents"`
	Count       int    `json:"count"`
}

// Copy is one time someone opened or reprinted a receipt.
type Copy struct {
	UserName  string    `json:"user_name"`
	Reason    string    `json:"reason"`
	CreatedAt time.Time `json:"created_at"`
}

// RecordCopy logs that `user` opened a copy of a receipt, for auditing.
func (s *Store) RecordCopy(ctx context.Context, saleID, user uuid.UUID, reason string) error {
	tag, err := s.pool.Exec(ctx, `
		INSERT INTO receipt_copies (sale_id, user_id, reason) SELECT id, $2, $3 FROM sales WHERE id = $1`,
		saleID, user, reason)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return httpx.NotFound("sale not found")
	}
	return nil
}

func (s *Store) Copies(ctx context.Context, saleID uuid.UUID) ([]Copy, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT COALESCE(u.name, 'Unknown'), c.reason, c.created_at
		FROM receipt_copies c LEFT JOIN users u ON u.id = c.user_id
		WHERE c.sale_id = $1 ORDER BY c.created_at DESC LIMIT 50`, saleID)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Copy, error) {
		var c Copy
		return c, row.Scan(&c.UserName, &c.Reason, &c.CreatedAt)
	})
	if items == nil {
		items = []Copy{}
	}
	return items, err
}

// Summary is an end-of-day style roll-up of completed sales.
type Summary struct {
	SaleCount     int           `json:"sale_count"`
	ItemCount     float64       `json:"item_count"`
	GrossCents    int64         `json:"gross_cents"` // before discounts
	DiscountCents int64         `json:"discount_cents"`
	TotalCents    int64         `json:"total_cents"` // taken from customers
	TaxCents      int64         `json:"tax_cents"`
	CostCents     *int64        `json:"cost_cents,omitempty"` // managers only
	ByMethod      []MethodTotal `json:"by_method"`
}

func (s *Store) Summary(ctx context.Context, r Range, withCost bool) (Summary, error) {
	var sum Summary
	var cost int64
	err := s.pool.QueryRow(ctx, `
		SELECT count(*), COALESCE(sum(s.total_cents + s.discount_cents), 0), COALESCE(sum(s.discount_cents), 0),
		       COALESCE(sum(s.total_cents), 0), COALESCE(sum(s.tax_cents), 0),
		       COALESCE((SELECT sum(i.qty) FROM sale_items i JOIN sales s ON s.id = i.sale_id
		                 WHERE s.status = 'completed' AND `+filter+`), 0)::float8,
		       COALESCE((SELECT sum(round(i.unit_cost_cents * i.qty)) FROM sale_items i JOIN sales s ON s.id = i.sale_id
		                 WHERE s.status = 'completed' AND `+filter+`), 0)::bigint
		FROM sales s
		WHERE s.status = 'completed' AND `+filter, r.args()...,
	).Scan(&sum.SaleCount, &sum.GrossCents, &sum.DiscountCents, &sum.TotalCents, &sum.TaxCents, &sum.ItemCount, &cost)
	if err != nil {
		return sum, err
	}
	if withCost {
		sum.CostCents = &cost
	}
	rows, err := s.pool.Query(ctx, `
		SELECT p.method::text, sum(p.amount_cents), count(DISTINCT p.sale_id)
		FROM payments p JOIN sales s ON s.id = p.sale_id
		WHERE s.status = 'completed' AND `+filter+`
		GROUP BY p.method ORDER BY sum(p.amount_cents) DESC`, r.args()...)
	if err != nil {
		return sum, err
	}
	sum.ByMethod, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (MethodTotal, error) {
		var m MethodTotal
		return m, row.Scan(&m.Method, &m.AmountCents, &m.Count)
	})
	if sum.ByMethod == nil {
		sum.ByMethod = []MethodTotal{}
	}
	return sum, err
}

// sortByProduct orders lines so concurrent sales lock stock rows in the same
// order and can't deadlock.
func sortByProduct(lines []pricedLine) {
	slices.SortFunc(lines, func(a, b pricedLine) int { return cmp.Compare(a.ProductID.String(), b.ProductID.String()) })
}
