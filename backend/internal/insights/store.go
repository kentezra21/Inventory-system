package insights

import (
	"context"
	"errors"
	"math"
	"slices"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// Staff -----------------------------------------------------------------------

// DayTotal is one day of someone's sales.
type DayTotal struct {
	Date       string `json:"date"`
	TotalCents int64  `json:"total_cents"`
	SaleCount  int    `json:"sale_count"`
}

// Staff is one employee's selling over a period.
type Staff struct {
	ID            uuid.UUID  `json:"id"`
	Name          string     `json:"name"`
	Role          string     `json:"role"`
	SaleCount     int        `json:"sale_count"`
	TotalCents    int64      `json:"total_cents"`
	DiscountCents int64      `json:"discount_cents"`
	Items         float64    `json:"items"`
	AvgTicket     int64      `json:"avg_ticket_cents"`
	ItemsPerSale  float64    `json:"items_per_sale"`
	DaysWorked    int        `json:"days_worked"`
	PerDayCents   int64      `json:"per_day_cents"` // average on the days they sold
	Customers     int        `json:"customers"`     // sales with a customer recorded
	FirstSale     *time.Time `json:"first_sale"`
	LastSale      *time.Time `json:"last_sale"`
	Daily         []DayTotal `json:"daily"`
}

// Staff ranks everyone who sold in [from, to) by revenue, with a day-by-day
// series for charts. Days follow the shop's clock (offsetMinutes east of UTC).
func (s *Store) Staff(ctx context.Context, from, to time.Time, offsetMinutes int) ([]Staff, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT u.id, u.name, u.role::text, count(s.id), sum(s.total_cents)::bigint, sum(s.discount_cents)::bigint,
		       COALESCE(sum((SELECT sum(i.qty) FROM sale_items i WHERE i.sale_id = s.id)), 0)::float8,
		       count(DISTINCT ((s.created_at + make_interval(mins => $3)) AT TIME ZONE 'UTC')::date),
		       count(s.id) FILTER (WHERE s.customer_phone <> ''),
		       min(s.created_at), max(s.created_at)
		FROM sales s JOIN users u ON u.id = s.cashier_id
		WHERE s.status = 'completed' AND s.created_at >= $1 AND s.created_at < $2
		GROUP BY u.id, u.name, u.role
		ORDER BY sum(s.total_cents) DESC, u.name`, from, to, offsetMinutes)
	if err != nil {
		return nil, err
	}
	staff, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Staff, error) {
		var x Staff
		err := row.Scan(&x.ID, &x.Name, &x.Role, &x.SaleCount, &x.TotalCents, &x.DiscountCents, &x.Items,
			&x.DaysWorked, &x.Customers, &x.FirstSale, &x.LastSale)
		if x.SaleCount > 0 {
			x.AvgTicket = x.TotalCents / int64(x.SaleCount)
			x.ItemsPerSale = math.Round(x.Items/float64(x.SaleCount)*10) / 10
		}
		if x.DaysWorked > 0 {
			x.PerDayCents = x.TotalCents / int64(x.DaysWorked)
		}
		return x, err
	})
	if err != nil {
		return nil, err
	}

	// One zero-filled series per person, at most 92 days.
	days := dayKeys(from, to, offsetMinutes, 92)
	type key struct {
		id  uuid.UUID
		day string
	}
	totals := map[key]DayTotal{}
	rows, err = s.pool.Query(ctx, `
		SELECT s.cashier_id, to_char(((s.created_at + make_interval(mins => $3)) AT TIME ZONE 'UTC')::date, 'YYYY-MM-DD'),
		       sum(s.total_cents)::bigint, count(*)
		FROM sales s
		WHERE s.status = 'completed' AND s.created_at >= $1 AND s.created_at < $2
		GROUP BY 1, 2`, from, to, offsetMinutes)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var k key
		var d DayTotal
		if err := rows.Scan(&k.id, &k.day, &d.TotalCents, &d.SaleCount); err != nil {
			rows.Close()
			return nil, err
		}
		d.Date = k.day
		totals[k] = d
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for i := range staff {
		staff[i].Daily = make([]DayTotal, len(days))
		for j, d := range days {
			t := totals[key{staff[i].ID, d}]
			t.Date = d
			staff[i].Daily[j] = t
		}
	}
	if staff == nil {
		staff = []Staff{}
	}
	return staff, nil
}

// dayKeys lists the shop's days from `from` to `to`, newest `limit` only.
func dayKeys(from, to time.Time, offsetMinutes, limit int) []string {
	shift := time.Duration(offsetMinutes) * time.Minute
	start := from.UTC().Add(shift)
	end := to.UTC().Add(shift).Add(-time.Nanosecond)
	first := time.Date(start.Year(), start.Month(), start.Day(), 0, 0, 0, 0, time.UTC)
	last := time.Date(end.Year(), end.Month(), end.Day(), 0, 0, 0, 0, time.UTC)
	var out []string
	for d := first; !d.After(last); d = d.AddDate(0, 0, 1) {
		out = append(out, d.Format("2006-01-02"))
	}
	if len(out) > limit {
		out = out[len(out)-limit:]
	}
	return out
}

// Customers -------------------------------------------------------------------

type Customer struct {
	Phone      string    `json:"phone"`
	Name       string    `json:"name"`
	Visits     int       `json:"visits"`
	TotalCents int64     `json:"total_cents"`
	AvgTicket  int64     `json:"avg_ticket_cents"`
	FirstVisit time.Time `json:"first_visit"`
	LastVisit  time.Time `json:"last_visit"`
	// Visits before the period too: a returning customer.
	Returning bool `json:"returning"`
}

// CustomerSummary compares sales with a customer recorded to all sales.
type CustomerSummary struct {
	Customers       int   `json:"customers"`
	Returning       int   `json:"returning"`
	IdentifiedSales int   `json:"identified_sales"`
	IdentifiedCents int64 `json:"identified_cents"`
	AllSales        int   `json:"all_sales"`
	AllCents        int64 `json:"all_cents"`
}

func (s *Store) Customers(ctx context.Context, from, to time.Time, limit int) ([]Customer, CustomerSummary, error) {
	var sum CustomerSummary
	rows, err := s.pool.Query(ctx, `
		SELECT s.customer_phone,
		       COALESCE((array_agg(s.customer_name ORDER BY s.created_at DESC) FILTER (WHERE s.customer_name <> ''))[1], ''),
		       count(*), sum(s.total_cents)::bigint, min(s.created_at), max(s.created_at),
		       EXISTS (SELECT 1 FROM sales p WHERE p.customer_phone = s.customer_phone AND p.status = 'completed'
		               AND p.created_at < $1)
		FROM sales s
		WHERE s.status = 'completed' AND s.customer_phone <> '' AND s.created_at >= $1 AND s.created_at < $2
		GROUP BY s.customer_phone
		ORDER BY sum(s.total_cents) DESC, max(s.created_at) DESC`, from, to)
	if err != nil {
		return nil, sum, err
	}
	all, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Customer, error) {
		var c Customer
		err := row.Scan(&c.Phone, &c.Name, &c.Visits, &c.TotalCents, &c.FirstVisit, &c.LastVisit, &c.Returning)
		if c.Visits > 0 {
			c.AvgTicket = c.TotalCents / int64(c.Visits)
		}
		return c, err
	})
	if err != nil {
		return nil, sum, err
	}
	for _, c := range all {
		sum.Customers++
		sum.IdentifiedSales += c.Visits
		sum.IdentifiedCents += c.TotalCents
		if c.Returning || c.Visits > 1 {
			sum.Returning++
		}
	}
	if err := s.pool.QueryRow(ctx, `
		SELECT count(*), COALESCE(sum(total_cents), 0)::bigint FROM sales
		WHERE status = 'completed' AND created_at >= $1 AND created_at < $2`, from, to).
		Scan(&sum.AllSales, &sum.AllCents); err != nil {
		return nil, sum, err
	}
	if len(all) > limit {
		all = all[:limit]
	}
	if all == nil {
		all = []Customer{}
	}
	return all, sum, nil
}

// Products --------------------------------------------------------------------

// Pace is how a product is selling compared with the rest of the shop.
type Pace string

const (
	PaceFast       Pace = "fast"
	PaceSteady     Pace = "steady"
	PaceSlow       Pace = "slow"
	PaceNotSelling Pace = "not_selling" // stock on the shelf, no sales in the window
	PaceIdle       Pace = "idle"        // no stock and no sales
)

type ProductInsight struct {
	ID              uuid.UUID  `json:"id"`
	Name            string     `json:"name"`
	SKU             string     `json:"sku"`
	OnHand          float64    `json:"on_hand"`
	Units           float64    `json:"units"`         // sold in the window
	RevenueCents    int64      `json:"revenue_cents"` // in the window
	PerDay          float64    `json:"per_day"`
	DaysOfCover     *float64   `json:"days_of_cover"` // on hand ÷ per day; null when not selling
	LastSale        *time.Time `json:"last_sale"`     // ever
	DaysSinceSale   *float64   `json:"days_since_sale"`
	Pace            Pace       `json:"pace"`
	AvgDaysToSell   *float64   `json:"avg_days_to_sell"`   // deliveries that sold out in the last 180 days
	DeliveriesTimed int        `json:"deliveries_timed"`   // how many that average covers
	CurrentSold     *float64   `json:"current_sold_share"` // of the oldest delivery still on the shelf, 0..1
	CurrentDays     *float64   `json:"current_days"`       // since it arrived
}

// Products works out each tracked product's pace over the last `window`
// days and how long its deliveries take to sell.
func (s *Store) Products(ctx context.Context, window int, now time.Time) ([]ProductInsight, error) {
	since := now.AddDate(0, 0, -window)
	rows, err := s.pool.Query(ctx, `
		SELECT p.id, p.name, p.sku,
		       COALESCE((SELECT sum(l.qty) FROM stock_levels l WHERE l.product_id = p.id), 0)::float8,
		       COALESCE(sold.units, 0)::float8, COALESCE(sold.revenue, 0)::bigint,
		       (SELECT max(s.created_at) FROM sale_items i JOIN sales s ON s.id = i.sale_id
		         WHERE i.product_id = p.id AND s.status = 'completed')
		FROM products p
		LEFT JOIN (
			SELECT i.product_id, sum(i.qty) AS units, sum(i.line_total_cents) AS revenue
			FROM sale_items i JOIN sales s ON s.id = i.sale_id
			WHERE s.status = 'completed' AND s.created_at >= $1
			GROUP BY i.product_id
		) sold ON sold.product_id = p.id
		WHERE p.deleted_at IS NULL AND p.active AND p.track_stock`, since)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (ProductInsight, error) {
		var x ProductInsight
		return x, row.Scan(&x.ID, &x.Name, &x.SKU, &x.OnHand, &x.Units, &x.RevenueCents, &x.LastSale)
	})
	if err != nil {
		return nil, err
	}

	// Pace: quartiles of daily sales among products that sold.
	var rates []float64
	for i := range items {
		x := &items[i]
		x.PerDay = math.Round(x.Units/float64(window)*100) / 100
		if x.Units > 0 {
			rates = append(rates, x.PerDay)
			cover := math.Round(math.Max(x.OnHand, 0)/(x.Units/float64(window))*10) / 10
			x.DaysOfCover = &cover
		}
		if x.LastSale != nil {
			d := daysBetween(*x.LastSale, now)
			x.DaysSinceSale = &d
		}
	}
	slices.Sort(rates)
	q := func(p float64) float64 {
		if len(rates) == 0 {
			return 0
		}
		return rates[int(math.Min(float64(len(rates)-1), math.Floor(p*float64(len(rates)))))]
	}
	low, high := q(0.25), q(0.75)
	for i := range items {
		x := &items[i]
		switch {
		case x.Units == 0 && x.OnHand > 0:
			x.Pace = PaceNotSelling
		case x.Units == 0:
			x.Pace = PaceIdle
		case len(rates) >= 4 && x.PerDay >= high:
			x.Pace = PaceFast
		case len(rates) >= 4 && x.PerDay <= low:
			x.Pace = PaceSlow
		default:
			x.Pace = PaceSteady
		}
	}

	// Time to sell, from each product's last 180 days of movements.
	histories, err := s.histories(ctx, nil, now.AddDate(0, 0, -180))
	if err != nil {
		return nil, err
	}
	for i := range items {
		x := &items[i]
		h, ok := histories[x.ID]
		if !ok {
			continue
		}
		deliveries := FIFO(h.opening, h.openingAt, h.moves)
		var total float64
		for _, d := range deliveries {
			if d.Opening || d.SoldOutAt == nil {
				continue
			}
			total += daysBetween(d.ReceivedAt, *d.SoldOutAt)
			x.DeliveriesTimed++
		}
		if x.DeliveriesTimed > 0 {
			avg := math.Round(total/float64(x.DeliveriesTimed)*10) / 10
			x.AvgDaysToSell = &avg
		}
		for _, d := range deliveries {
			if d.Remaining > 0 && !d.Opening {
				share := math.Round(d.Sold()/d.Qty*100) / 100
				days := daysBetween(d.ReceivedAt, now)
				x.CurrentSold, x.CurrentDays = &share, &days
				break
			}
		}
	}

	slices.SortFunc(items, func(a, b ProductInsight) int {
		if a.PerDay != b.PerDay {
			if a.PerDay > b.PerDay {
				return -1
			}
			return 1
		}
		return compareStrings(a.Name, b.Name)
	})
	if items == nil {
		items = []ProductInsight{}
	}
	return items, nil
}

func compareStrings(a, b string) int {
	switch {
	case a < b:
		return -1
	case a > b:
		return 1
	}
	return 0
}

type history struct {
	opening   float64
	openingAt time.Time
	moves     []Move
}

// histories loads movements since `since` (and the balance before it) for
// the given products, or all tracked products when ids is nil.
func (s *Store) histories(ctx context.Context, ids []uuid.UUID, since time.Time) (map[uuid.UUID]*history, error) {
	out := map[uuid.UUID]*history{}
	rows, err := s.pool.Query(ctx, `
		SELECT m.product_id, COALESCE(sum(m.delta), 0)::float8
		FROM stock_movements m JOIN products p ON p.id = m.product_id
		WHERE m.created_at < $1 AND p.track_stock AND ($2::uuid[] IS NULL OR m.product_id = ANY($2))
		GROUP BY m.product_id`, since, ids)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var id uuid.UUID
		h := &history{openingAt: since}
		if err := rows.Scan(&id, &h.opening); err != nil {
			rows.Close()
			return nil, err
		}
		out[id] = h
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows, err = s.pool.Query(ctx, `
		SELECT m.product_id, m.created_at, m.delta::float8, m.type = 'receive', m.expiry_date
		FROM stock_movements m JOIN products p ON p.id = m.product_id
		WHERE m.created_at >= $1 AND p.track_stock AND ($2::uuid[] IS NULL OR m.product_id = ANY($2))
		ORDER BY m.product_id, m.created_at, m.id`, since, ids)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var id uuid.UUID
		var m Move
		if err := rows.Scan(&id, &m.At, &m.Delta, &m.Receive, &m.Expiry); err != nil {
			rows.Close()
			return nil, err
		}
		h := out[id]
		if h == nil {
			h = &history{openingAt: since}
			out[id] = h
		}
		h.moves = append(h.moves, m)
	}
	return out, rows.Err()
}

// SellThrough is one product's deliveries over the last `days` days and how
// each has sold.
func (s *Store) SellThrough(ctx context.Context, id uuid.UUID, days int, now time.Time) (string, []Delivery, error) {
	var name string
	err := s.pool.QueryRow(ctx, `SELECT name FROM products WHERE id = $1 AND deleted_at IS NULL`, id).Scan(&name)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil, ErrNotFound
	}
	if err != nil {
		return "", nil, err
	}
	hs, err := s.histories(ctx, []uuid.UUID{id}, now.AddDate(0, 0, -days))
	if err != nil {
		return "", nil, err
	}
	out := []Delivery{}
	if h, ok := hs[id]; ok {
		out = FIFO(h.opening, h.openingAt, h.moves)
	}
	slices.Reverse(out) // newest first
	return name, out, nil
}

var ErrNotFound = errors.New("not found")

// Expiry ----------------------------------------------------------------------

type Expiring struct {
	ProductID  uuid.UUID `json:"product_id"`
	Name       string    `json:"name"`
	SKU        string    `json:"sku"`
	ExpiryDate string    `json:"expiry_date"`
	DaysLeft   int       `json:"days_left"` // negative when already expired
	Remaining  float64   `json:"remaining"` // of that delivery, still on the shelf
	ReceivedAt time.Time `json:"received_at"`
	PriceCents int64     `json:"price_cents"`
	CostCents  int64     `json:"cost_cents"`
}

// Expiring lists dated deliveries with stock left that expire within `days`
// (already expired ones included), soonest first. What's left of each
// delivery follows the FIFO replay of the product's movements.
func (s *Store) Expiring(ctx context.Context, days int, today time.Time) ([]Expiring, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT DISTINCT m.product_id FROM stock_movements m JOIN products p ON p.id = m.product_id
		WHERE m.expiry_date IS NOT NULL AND p.deleted_at IS NULL AND p.track_stock`)
	if err != nil {
		return nil, err
	}
	ids, err := pgx.CollectRows(rows, pgx.RowTo[uuid.UUID])
	if err != nil || len(ids) == 0 {
		return []Expiring{}, err
	}
	// Whole history for these products: an old delivery may still be on the shelf.
	hs, err := s.histories(ctx, ids, time.Date(2000, 1, 1, 0, 0, 0, 0, time.UTC))
	if err != nil {
		return nil, err
	}
	rows, err = s.pool.Query(ctx, `SELECT id, name, sku, price_cents, cost_cents FROM products WHERE id = ANY($1)`, ids)
	if err != nil {
		return nil, err
	}
	type info struct {
		name, sku   string
		price, cost int64
	}
	products := map[uuid.UUID]info{}
	for rows.Next() {
		var id uuid.UUID
		var p info
		if err := rows.Scan(&id, &p.name, &p.sku, &p.price, &p.cost); err != nil {
			rows.Close()
			return nil, err
		}
		products[id] = p
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	day := time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC)
	out := []Expiring{}
	for id, h := range hs {
		for _, d := range FIFO(h.opening, h.openingAt, h.moves) {
			if d.Expiry == nil || d.Remaining <= 0 {
				continue
			}
			exp := time.Date(d.Expiry.Year(), d.Expiry.Month(), d.Expiry.Day(), 0, 0, 0, 0, time.UTC)
			left := int(math.Round(exp.Sub(day).Hours() / 24))
			if left > days {
				continue
			}
			p := products[id]
			out = append(out, Expiring{
				ProductID: id, Name: p.name, SKU: p.sku, ExpiryDate: exp.Format("2006-01-02"), DaysLeft: left,
				Remaining: d.Remaining, ReceivedAt: d.ReceivedAt, PriceCents: p.price, CostCents: p.cost,
			})
		}
	}
	slices.SortFunc(out, func(a, b Expiring) int {
		if a.DaysLeft != b.DaysLeft {
			return a.DaysLeft - b.DaysLeft
		}
		return compareStrings(a.Name, b.Name)
	})
	return out, nil
}
