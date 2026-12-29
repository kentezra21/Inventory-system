package sales

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/events"
)

// Integration test: runs only when TEST_DATABASE_URL points at a disposable
// Postgres database, e.g. the one from docker compose.
func newTestStore(t *testing.T) (*Store, *pgxpool.Pool) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	if err := db.Migrate(url); err != nil {
		t.Fatal(err)
	}
	pool, err := db.Connect(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return NewStore(pool), pool
}

func seed(t *testing.T, pool *pgxpool.Pool, price, cost int64, taxBP int, onHand float64) uuid.UUID {
	t.Helper()
	ctx := context.Background()
	var id uuid.UUID
	sku := "SALE-" + uuid.NewString()[:8]
	if err := pool.QueryRow(ctx,
		`INSERT INTO products (sku, name, price_cents, cost_cents, tax_rate_bp, reorder_level)
		 VALUES ($1, $1, $2, $3, $4, 2) RETURNING id`, sku, price, cost, taxBP).Scan(&id); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx,
		`INSERT INTO stock_levels (product_id, location_id, qty)
		 SELECT $1, id, $2 FROM locations WHERE active ORDER BY created_at, name LIMIT 1`, id, onHand); err != nil {
		t.Fatal(err)
	}
	return id
}

func cashier(t *testing.T, pool *pgxpool.Pool) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO users (email, name, password_hash, role) VALUES ($1, 'Till Tester', 'x', 'cashier') RETURNING id`,
		uuid.NewString()+"@test.local").Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func input(t *testing.T, items []ItemInput, discount int64, pay ...PaymentLine) CreateInput {
	t.Helper()
	in := CreateInput{ClientSaleID: uuid.New(), Items: items, DiscountCents: discount, Payments: pay}
	if err := in.Normalize(time.Now()); err != nil {
		t.Fatal(err)
	}
	return in
}

func TestCreateSaleDeductsStockAndIsIdempotent(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	milk := seed(t, pool, 11600, 9000, 1600, 10)
	bag := seed(t, pool, 500, 100, 0, 1)
	start := time.Now().Add(-time.Second)

	in := input(t, []ItemInput{{ProductID: milk, Qty: 2}, {ProductID: bag, Qty: 1}}, 2370,
		PaymentLine{Method: "cash", AmountCents: 50000})
	sale, err := s.Create(ctx, user, in)
	if err != nil {
		t.Fatal(err)
	}
	if sale.TotalCents != 21330 || sale.TaxCents != 2880 || sale.DiscountCents != 2370 || *sale.ChangeCents != 28670 {
		t.Fatalf("totals: %+v", sale)
	}
	if sale.ReceiptNo == 0 || sale.CashierName != "Till Tester" || len(sale.Items) != 2 || sale.NeedsReview {
		t.Fatalf("header: %+v", sale)
	}
	if len(sale.Payments) != 1 || sale.Payments[0].AmountCents != 21330 {
		t.Fatalf("payments: %+v", sale.Payments)
	}
	left := map[uuid.UUID]float64{}
	for _, a := range sale.StockAfter {
		left[a.ProductID] = a.Qty
	}
	if left[milk] != 8 || left[bag] != 0 {
		t.Fatalf("stock after: %+v", sale.StockAfter)
	}

	again, err := s.Create(ctx, user, in)
	if err != nil || !again.Duplicate || again.ID != sale.ID {
		t.Fatalf("a retry should return the same sale: %+v %v", again, err)
	}
	var movements int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM stock_movements WHERE ref_id = $1`, sale.ID).Scan(&movements); err != nil {
		t.Fatal(err)
	}
	if movements != 2 {
		t.Fatalf("a retry must not deduct stock twice: %d movements", movements)
	}

	sum, err := s.Summary(ctx, Range{From: start, To: time.Now().Add(time.Minute), CashierID: &user}, true)
	if err != nil {
		t.Fatal(err)
	}
	if sum.SaleCount != 1 || sum.TotalCents != 21330 || sum.GrossCents != 23700 || sum.DiscountCents != 2370 ||
		*sum.CostCents != 18100 || len(sum.ByMethod) != 1 || sum.ByMethod[0].Method != "cash" {
		t.Fatalf("summary: %+v", sum)
	}
}

func TestHourlyAndBreakdownFollowTheFilters(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	p := seed(t, pool, 1000, 500, 0, 10)
	start := time.Now().Add(-time.Second)
	for _, qty := range []float64{1, 3} {
		if _, err := s.Create(ctx, user, input(t, []ItemInput{{ProductID: p, Qty: qty}}, 0,
			PaymentLine{Method: "cash", AmountCents: int64(qty) * 1000})); err != nil {
			t.Fatal(err)
		}
	}
	// Scoped to this test's cashier: the test database keeps other tests' sales.
	rg := Range{From: start, To: time.Now().Add(time.Minute), CashierID: &user}

	hours, err := s.Hourly(ctx, rg, 0)
	if err != nil {
		t.Fatal(err)
	}
	var total int64
	var busy int
	for i, h := range hours {
		if h.Hour != i {
			t.Fatalf("hour %d at index %d", h.Hour, i)
		}
		total += h.TotalCents
		if h.SaleCount > 0 {
			busy++
		}
	}
	if len(hours) != 24 || total != 4000 || busy == 0 || busy > 2 {
		t.Fatalf("hourly: %d rows, %d total, %d busy hours", len(hours), total, busy)
	}

	byCashier, err := s.Breakdown(ctx, rg, ByCashier)
	if err != nil {
		t.Fatal(err)
	}
	if len(byCashier) != 1 || byCashier[0].ID != user || byCashier[0].Name != "Till Tester" ||
		byCashier[0].TotalCents != 4000 || byCashier[0].SaleCount != 2 || byCashier[0].ItemCount != 4 {
		t.Fatalf("by cashier: %+v", byCashier)
	}
	byLocation, err := s.Breakdown(ctx, rg, ByLocation)
	if err != nil {
		t.Fatal(err)
	}
	if len(byLocation) != 1 || byLocation[0].TotalCents != 4000 || byLocation[0].Name == "" {
		t.Fatalf("by location: %+v", byLocation)
	}

	// The location filter narrows every report the same way.
	loc := byLocation[0].ID
	rg.LocationID = &loc
	if sum, err := s.Summary(ctx, rg, false); err != nil || sum.SaleCount != 2 {
		t.Fatalf("summary at the sale's location: %+v %v", sum, err)
	}
	elsewhere := uuid.New()
	rg.LocationID = &elsewhere
	if sum, err := s.Summary(ctx, rg, false); err != nil || sum.SaleCount != 0 {
		t.Fatalf("summary elsewhere: %+v %v", sum, err)
	}
	if top, err := s.TopProducts(ctx, rg, 5); err != nil || len(top) != 0 {
		t.Fatalf("top products elsewhere: %+v %v", top, err)
	}
	if groups, err := s.Breakdown(ctx, rg, ByCashier); err != nil || len(groups) != 0 {
		t.Fatalf("breakdown elsewhere: %+v %v", groups, err)
	}
	days, err := s.Daily(ctx, 1, 0, time.Now(), rg)
	if err != nil || len(days) != 1 || days[0].SaleCount != 0 {
		t.Fatalf("daily elsewhere: %+v %v", days, err)
	}
}

func TestOversellingIsFlaggedForReview(t *testing.T) {
	s, pool := newTestStore(t)
	user := cashier(t, pool)
	p := seed(t, pool, 1000, 500, 0, 1)
	sale, err := s.Create(context.Background(), user,
		input(t, []ItemInput{{ProductID: p, Qty: 3}}, 0, PaymentLine{Method: "card", AmountCents: 3000}))
	if err != nil {
		t.Fatal(err)
	}
	if !sale.NeedsReview || sale.StockAfter[0].Qty != -2 {
		t.Fatalf("expected a review flag and -2 on hand: %+v", sale)
	}
}

func TestForecastFromRecentSales(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	p := seed(t, pool, 1000, 500, 0, 30)
	if _, err := s.Create(ctx, user,
		input(t, []ItemInput{{ProductID: p, Qty: 14}}, 0, PaymentLine{Method: "cash", AmountCents: 14000})); err != nil {
		t.Fatal(err)
	}
	items, err := s.Forecast(ctx, 7, 14, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	for _, f := range items {
		if f.ProductID == p {
			// 14 sold over 7 days = 2/day; 16 left = 8 days; order 2×14 + 2 − 16 = 14.
			if f.AvgDaily != 2 || f.DaysLeft == nil || *f.DaysLeft != 8 || f.SuggestedOrder != 14 {
				t.Fatalf("forecast: %+v", f)
			}
			return
		}
	}
	t.Fatal("product missing from the forecast")
}

func TestOfflineSaleKeepsItsPricesAndIsAlwaysAccepted(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	p := seed(t, pool, 2000, 500, 1600, 5)
	// Since the sale was rung up, the price went up and the product was retired.
	if _, err := pool.Exec(ctx, `UPDATE products SET price_cents = 2500, active = false WHERE id = $1`, p); err != nil {
		t.Fatal(err)
	}
	price, tax := int64(1160), 1600
	items := []ItemInput{{ProductID: p, Qty: 2, UnitPriceCents: &price, TaxRateBP: &tax, Name: "Milk 1L"}}

	if _, err := s.Create(ctx, user, input(t, items, 0, PaymentLine{Method: "card", AmountCents: 2320})); err == nil {
		t.Fatal("an online sale of a retired product should be refused")
	}

	in := input(t, items, 0, PaymentLine{Method: "card", AmountCents: 2000}) // 320 short
	in.Offline = true
	sale, err := s.Create(ctx, user, in)
	if err != nil {
		t.Fatal(err)
	}
	if sale.TotalCents != 2320 || sale.TaxCents != 320 || sale.Items[0].Name != "Milk 1L" ||
		sale.Items[0].UnitPriceCents != 1160 {
		t.Fatalf("offline sale should keep its snapshot: %+v", sale)
	}
	if !sale.NeedsReview || sale.Payments[0].AmountCents != 2000 || sale.StockAfter[0].Qty != 3 {
		t.Fatalf("a short payment should be recorded as paid and flagged: %+v", sale)
	}
}

type recorder struct{ events []string }

func (r *recorder) Publish(_ context.Context, typ string, data any) {
	if st, ok := data.(events.Stock); ok {
		typ += ":" + st.Status
	}
	r.events = append(r.events, typ)
}

func TestCreateSalePublishesEvents(t *testing.T) {
	s, pool := newTestStore(t)
	rec := &recorder{}
	s.WithEvents(rec)
	ctx := context.Background()
	user := cashier(t, pool)
	plenty := seed(t, pool, 1000, 500, 0, 50)
	lowing := seed(t, pool, 1000, 500, 0, 3) // reorder level is 2
	running := seed(t, pool, 1000, 500, 0, 1)

	in := input(t, []ItemInput{{ProductID: plenty, Qty: 1}, {ProductID: lowing, Qty: 1}, {ProductID: running, Qty: 1}}, 0,
		PaymentLine{Method: "card", AmountCents: 3000})
	if _, err := s.Create(ctx, user, in); err != nil {
		t.Fatal(err)
	}
	got := strings.Join(rec.events, ",")
	if !strings.HasPrefix(got, events.SaleCreated+",") ||
		!strings.Contains(got, events.StockLow+":low") || !strings.Contains(got, events.StockLow+":out") ||
		len(rec.events) != 3 {
		t.Fatalf("events: %v", rec.events)
	}

	// A retry records nothing new, so it announces nothing.
	rec.events = nil
	if _, err := s.Create(ctx, user, in); err != nil || len(rec.events) != 0 {
		t.Fatalf("retry published %v (%v)", rec.events, err)
	}
}

// Cable sold by the metre: the line keeps its unit, and its total is the
// price times a decimal quantity, rounded to the cent like the till does.
func TestSaleByTheMetre(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := cashier(t, pool)
	cable := seed(t, pool, 8550, 4000, 0, 100)
	if _, err := pool.Exec(ctx, `UPDATE products SET unit = 'm' WHERE id = $1`, cable); err != nil {
		t.Fatal(err)
	}
	sale, err := s.Create(ctx, user, input(t, []ItemInput{{ProductID: cable, Qty: 2.35}}, 0,
		PaymentLine{Method: "cash", AmountCents: 20093}))
	if err != nil {
		t.Fatal(err)
	}
	// 85.50 × 2.35 = 200.925, rounded half away from zero to 200.93.
	if len(sale.Items) != 1 || sale.Items[0].Unit != "m" || sale.Items[0].Qty != 2.35 || sale.TotalCents != 20093 {
		t.Fatalf("sale %+v, items %+v", sale, sale.Items)
	}
	if left := sale.StockAfter[0].Qty; left != 97.65 {
		t.Fatalf("%v m left, want 97.65", left)
	}
	again, err := s.Get(ctx, sale.ID)
	if err != nil || again.Items[0].Unit != "m" {
		t.Fatalf("read back: %+v %v", again.Items, err)
	}
}
