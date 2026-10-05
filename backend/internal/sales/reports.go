package sales

import (
	"cmp"
	"context"
	"math"
	"slices"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

type DayTotal struct {
	Date       string `json:"date"` // YYYY-MM-DD in the caller's time zone
	TotalCents int64  `json:"total_cents"`
	SaleCount  int    `json:"sale_count"`
}

// Daily returns one row per day for the last `days` days (today included),
// with days grouped by the caller's UTC offset so "today" is the shop's day.
// Only the cashier and location of `r` are used; its times are ignored.
func (s *Store) Daily(ctx context.Context, days, offsetMinutes int, now time.Time, r Range) ([]DayTotal, error) {
	rows, err := s.pool.Query(ctx, `
		WITH bounds AS (
			SELECT (($1::timestamptz + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date AS today
		), series AS (
			SELECT generate_series(today - ($3 - 1), today, interval '1 day')::date AS day FROM bounds
		)
		SELECT to_char(d.day, 'YYYY-MM-DD'), COALESCE(sum(s.total_cents), 0)::bigint, count(s.id)
		FROM series d
		LEFT JOIN sales s ON s.status = 'completed'
		     AND ((s.created_at + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date = d.day
		     AND ($4::uuid IS NULL OR s.cashier_id = $4) AND ($5::uuid IS NULL OR s.location_id = $5)
		GROUP BY d.day ORDER BY d.day`, now, offsetMinutes, days, r.CashierID, r.LocationID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (DayTotal, error) {
		var d DayTotal
		return d, row.Scan(&d.Date, &d.TotalCents, &d.SaleCount)
	})
}

type TopProduct struct {
	ProductID    uuid.UUID `json:"product_id"`
	Name         string    `json:"name"`
	Qty          float64   `json:"qty"`
	RevenueCents int64     `json:"revenue_cents"` // before sale discounts
}

func (s *Store) TopProducts(ctx context.Context, r Range, limit int) ([]TopProduct, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT i.product_id, p.name, sum(i.qty)::float8, sum(i.line_total_cents)::bigint
		FROM sale_items i JOIN sales s ON s.id = i.sale_id JOIN products p ON p.id = i.product_id
		WHERE s.status = 'completed' AND `+filter+`
		GROUP BY i.product_id, p.name
		ORDER BY sum(i.line_total_cents) DESC, p.name LIMIT $5`, append(r.args(), limit)...)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (TopProduct, error) {
		var t TopProduct
		return t, row.Scan(&t.ProductID, &t.Name, &t.Qty, &t.RevenueCents)
	})
	if items == nil {
		items = []TopProduct{}
	}
	return items, err
}

type HourTotal struct {
	Hour       int   `json:"hour"` // 0-23 on the shop's clock
	TotalCents int64 `json:"total_cents"`
	SaleCount  int   `json:"sale_count"`
}

// Hourly sums the sales in `r` by hour of day (24 rows, zero-filled). Over a
// range longer than a day it shows the shape of a typical day.
func (s *Store) Hourly(ctx context.Context, r Range, offsetMinutes int) ([]HourTotal, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT h, COALESCE(sum(s.total_cents), 0)::bigint, count(s.id)
		FROM generate_series(0, 23) h
		LEFT JOIN sales s ON s.status = 'completed' AND `+filter+`
		     AND extract(hour FROM (s.created_at + make_interval(mins => $5)) AT TIME ZONE 'UTC') = h
		GROUP BY h ORDER BY h`, append(r.args(), offsetMinutes)...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (HourTotal, error) {
		var t HourTotal
		return t, row.Scan(&t.Hour, &t.TotalCents, &t.SaleCount)
	})
}

// GroupTotal is one cashier's or one location's share of the sales in a range.
type GroupTotal struct {
	ID         uuid.UUID `json:"id"`
	Name       string    `json:"name"`
	TotalCents int64     `json:"total_cents"`
	SaleCount  int       `json:"sale_count"`
	ItemCount  float64   `json:"item_count"`
}

// GroupBy names what a breakdown is split by.
type GroupBy string

const (
	ByCashier  GroupBy = "cashier"
	ByLocation GroupBy = "location"
)

// Breakdown splits the sales in `r` per cashier or per location, biggest
// first. Cashiers and locations without sales in the range are left out.
func (s *Store) Breakdown(ctx context.Context, r Range, by GroupBy) ([]GroupTotal, error) {
	join := `JOIN users g ON g.id = s.cashier_id`
	if by == ByLocation {
		join = `JOIN locations g ON g.id = s.location_id`
	}
	rows, err := s.pool.Query(ctx, `
		SELECT g.id, g.name, sum(s.total_cents)::bigint, count(s.id),
		       COALESCE(sum((SELECT sum(i.qty) FROM sale_items i WHERE i.sale_id = s.id)), 0)::float8
		FROM sales s `+join+`
		WHERE s.status = 'completed' AND `+filter+`
		GROUP BY g.id, g.name
		ORDER BY sum(s.total_cents) DESC, g.name`, r.args()...)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (GroupTotal, error) {
		var g GroupTotal
		return g, row.Scan(&g.ID, &g.Name, &g.TotalCents, &g.SaleCount, &g.ItemCount)
	})
	if items == nil {
		items = []GroupTotal{}
	}
	return items, err
}

// StockValue is what the stock on hand is worth.
type StockValue struct {
	CostCents   int64   `json:"cost_cents"`   // on hand × unit cost
	RetailCents int64   `json:"retail_cents"` // on hand × shelf price
	Units       float64 `json:"units"`
	Products    int     `json:"products"` // stock-tracked active products with stock
}

func (s *Store) StockValue(ctx context.Context) (StockValue, error) {
	var v StockValue
	err := s.pool.QueryRow(ctx, `
		SELECT COALESCE(sum(round(GREATEST(l.qty, 0) * p.cost_cents)), 0)::bigint,
		       COALESCE(sum(round(GREATEST(l.qty, 0) * p.price_cents)), 0)::bigint,
		       COALESCE(sum(GREATEST(l.qty, 0)), 0)::float8,
		       count(DISTINCT p.id) FILTER (WHERE l.qty > 0)
		FROM stock_levels l JOIN products p ON p.id = l.product_id
		WHERE p.deleted_at IS NULL AND p.active AND p.track_stock`).
		Scan(&v.CostCents, &v.RetailCents, &v.Units, &v.Products)
	return v, err
}

// Forecast estimates when each product runs out from its recent sales rate.
type Forecast struct {
	ProductID      uuid.UUID `json:"product_id"`
	Name           string    `json:"name"`
	SKU            string    `json:"sku"`
	Qty            float64   `json:"qty"`
	ReorderLevel   float64   `json:"reorder_level"`
	SoldInWindow   float64   `json:"sold_in_window"`
	AvgDaily       float64   `json:"avg_daily"`
	DaysLeft       *float64  `json:"days_left"`       // null when nothing sold in the window
	StockoutDate   *string   `json:"stockout_date"`   // YYYY-MM-DD, null when not selling
	SuggestedOrder float64   `json:"suggested_order"` // to cover `cover` days, rounded up
}

// Forecast uses sales over the last `window` days and suggests an order that
// brings stock up to `cover` days of sales (plus the reorder level).
func (s *Store) Forecast(ctx context.Context, window, cover int, now time.Time) ([]Forecast, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT p.id, p.name, p.sku,
		       COALESCE((SELECT sum(l.qty) FROM stock_levels l WHERE l.product_id = p.id), 0)::float8,
		       p.reorder_level::float8,
		       COALESCE((SELECT sum(i.qty) FROM sale_items i JOIN sales s ON s.id = i.sale_id
		                 WHERE i.product_id = p.id AND s.status = 'completed'
		                   AND s.created_at >= $1::timestamptz - make_interval(days => $2)), 0)::float8
		FROM products p
		WHERE p.deleted_at IS NULL AND p.active AND p.track_stock`, now, window)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Forecast, error) {
		var f Forecast
		return f, row.Scan(&f.ProductID, &f.Name, &f.SKU, &f.Qty, &f.ReorderLevel, &f.SoldInWindow)
	})
	if err != nil {
		return nil, err
	}
	for i := range items {
		f := &items[i]
		f.AvgDaily = math.Round(f.SoldInWindow/float64(window)*1000) / 1000
		if f.AvgDaily > 0 {
			left := math.Max(0, f.Qty) / f.AvgDaily
			left = math.Round(left*10) / 10
			f.DaysLeft = &left
			date := now.Add(time.Duration(left * 24 * float64(time.Hour))).Format("2006-01-02")
			f.StockoutDate = &date
		}
		target := f.AvgDaily*float64(cover) + f.ReorderLevel
		f.SuggestedOrder = math.Max(0, math.Ceil(target-f.Qty))
	}
	sortForecast(items)
	if items == nil {
		items = []Forecast{}
	}
	return items, nil
}

// sortForecast puts the soonest stock-outs first, then products already
// at or below their reorder level, then the rest by name.
func sortForecast(items []Forecast) {
	rank := func(f Forecast) (int, float64) {
		switch {
		case f.DaysLeft != nil:
			return 0, *f.DaysLeft
		case f.Qty <= f.ReorderLevel:
			return 1, f.Qty
		default:
			return 2, 0
		}
	}
	slices.SortFunc(items, func(a, b Forecast) int {
		ga, va := rank(a)
		gb, vb := rank(b)
		return cmp.Or(cmp.Compare(ga, gb), cmp.Compare(va, vb), cmp.Compare(a.Name, b.Name))
	})
}
