package insights

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/inventory"
	"github.com/kentezra21/inventory-system/backend/internal/sales"
)

// Integration test over the real stores, so the reports read what the POS
// and stock screens actually write.
func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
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
	return pool
}

func user(t *testing.T, pool *pgxpool.Pool, name, role string) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO users (email, name, password_hash, role) VALUES ($1, $2, 'x', $3) RETURNING id`,
		uuid.NewString()+"@test.local", name, role).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func product(t *testing.T, pool *pgxpool.Pool, name string) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO products (sku, name, price_cents, cost_cents, tax_rate_bp) VALUES ($1, $2, 10000, 6000, 1600) RETURNING id`,
		"INS-"+uuid.NewString()[:8], name).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func qty(v float64) *float64 { return &v }

func TestCaptureModeExpiryAndSellThrough(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	inv := inventory.NewStore(pool)
	mgr := user(t, pool, "Manager Mo", "manager")
	milk := product(t, pool, "Test Milk "+uuid.NewString()[:4])

	// Stock entry is refused until a manager turns capture mode on.
	if err := inv.SetCaptureMode(ctx, mgr, false, nil, time.Now()); err != nil {
		t.Fatal(err)
	}
	guarded := inventory.RequireCaptureMode(inv)(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	post := func() int {
		rec := httptest.NewRecorder()
		guarded.ServeHTTP(rec, httptest.NewRequest("POST", "/inventory/movements", nil))
		return rec.Code
	}
	if code := post(); code != http.StatusForbidden {
		t.Fatalf("stock entry with capture mode off: %d", code)
	}
	until := time.Now().Add(2 * time.Hour)
	if err := inv.SetCaptureMode(ctx, mgr, true, &until, time.Now()); err != nil {
		t.Fatal(err)
	}
	if code := post(); code != http.StatusNoContent {
		t.Fatalf("stock entry with capture mode on: %d", code)
	}
	c, _ := inv.CaptureMode(ctx, time.Now())
	if !c.On || c.ChangedBy != "Manager Mo" || c.Until == nil {
		t.Fatalf("capture mode: %+v", c)
	}
	if c, _ := inv.CaptureMode(ctx, time.Now().Add(3*time.Hour)); c.On {
		t.Fatal("capture mode should switch itself off at its end time")
	}

	// Two deliveries: one expires in 3 days, one in 40. Sell 8 of the first 10.
	soon := time.Now().AddDate(0, 0, 3).Format("2006-01-02")
	later := time.Now().AddDate(0, 0, 40).Format("2006-01-02")
	for _, exp := range []string{soon, later} {
		in := inventory.BatchInput{Type: inventory.TypeReceive, Items: []inventory.ItemInput{{ProductID: milk, Quantity: qty(10), ExpiryDate: &exp}}}
		if err := in.Normalize(); err != nil {
			t.Fatal(err)
		}
		if _, err := inv.Record(ctx, mgr, in); err != nil {
			t.Fatal(err)
		}
	}
	adj := inventory.BatchInput{Type: inventory.TypeAdjust, Items: []inventory.ItemInput{{ProductID: milk, Delta: qty(-8)}}}
	if err := adj.Normalize(); err != nil {
		t.Fatal(err)
	}
	if _, err := inv.Record(ctx, mgr, adj); err != nil {
		t.Fatal(err)
	}

	s := NewStore(pool)
	exp, err := s.Expiring(ctx, 30, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	var mine []Expiring
	for _, e := range exp {
		if e.ProductID == milk {
			mine = append(mine, e)
		}
	}
	if len(mine) != 1 || mine[0].ExpiryDate != soon || mine[0].Remaining != 2 || mine[0].DaysLeft != 3 {
		t.Fatalf("expiring within 30 days should be 2 left of the first delivery: %+v", mine)
	}

	name, deliveries, err := s.SellThrough(ctx, milk, 30, time.Now())
	if err != nil || name == "" || len(deliveries) != 2 || deliveries[1].Sold() != 8 || deliveries[0].Sold() != 0 {
		t.Fatalf("sell-through (newest first): %+v %v", deliveries, err)
	}
	if _, _, err := s.SellThrough(ctx, uuid.New(), 30, time.Now()); err != ErrNotFound {
		t.Fatalf("unknown product: %v", err)
	}
}

func TestStaffCustomersAndProducts(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	ss := sales.NewStore(pool)
	ann := user(t, pool, "Ann "+uuid.NewString()[:4], "cashier")
	ben := user(t, pool, "Ben "+uuid.NewString()[:4], "cashier")
	fast := product(t, pool, "Fast "+uuid.NewString()[:4])
	slow := product(t, pool, "Slow "+uuid.NewString()[:4])
	if _, err := pool.Exec(ctx, `INSERT INTO stock_levels (product_id, location_id, qty)
		SELECT p, (SELECT id FROM locations WHERE active ORDER BY created_at, name LIMIT 1), 100 FROM unnest($1::uuid[]) p`,
		[]uuid.UUID{fast, slow}); err != nil {
		t.Fatal(err)
	}
	start := time.Now().Add(-time.Second)
	phone := fmt.Sprintf("07%08d", time.Now().UnixNano()%100_000_000)
	sell := func(who, p uuid.UUID, n float64, customer string) {
		t.Helper()
		in := sales.CreateInput{ClientSaleID: uuid.New(), Items: []sales.ItemInput{{ProductID: p, Qty: n}},
			Payments: []sales.PaymentLine{{Method: "cash", AmountCents: int64(n) * 10000}}, CustomerPhone: customer,
			CustomerName: map[bool]string{true: "Wanjiku", false: ""}[customer != ""]}
		if err := in.Normalize(time.Now()); err != nil {
			t.Fatal(err)
		}
		if _, err := ss.Create(ctx, who, in); err != nil {
			t.Fatal(err)
		}
	}
	sell(ann, fast, 3, phone)
	sell(ann, fast, 2, "")
	sell(ben, slow, 1, phone[:4]+" "+phone[4:]) // same phone, typed with a space
	end := time.Now().Add(time.Minute)

	st := NewStore(pool)
	staff, err := st.Staff(ctx, start, end, 0)
	if err != nil {
		t.Fatal(err)
	}
	byID := map[uuid.UUID]Staff{}
	for _, x := range staff {
		byID[x.ID] = x
	}
	a, b := byID[ann], byID[ben]
	if a.SaleCount != 2 || a.TotalCents != 50000 || a.AvgTicket != 25000 || a.Items != 5 || a.Customers != 1 ||
		len(a.Daily) == 0 || a.Daily[len(a.Daily)-1].TotalCents != 50000 || b.TotalCents != 10000 {
		t.Fatalf("staff: ann %+v ben %+v", a, b)
	}

	customers, sum, err := st.Customers(ctx, start, end, 10)
	if err != nil {
		t.Fatal(err)
	}
	var c *Customer
	for i := range customers {
		if customers[i].Phone == phone {
			c = &customers[i]
		}
	}
	if c == nil || c.Visits != 2 || c.TotalCents != 40000 || c.Name != "Wanjiku" || sum.IdentifiedSales < 2 {
		t.Fatalf("customers: %+v %+v", customers, sum)
	}

	products, err := st.Products(ctx, 30, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range products {
		if p.ID == fast && (p.Units != 5 || p.LastSale == nil || p.DaysOfCover == nil) {
			t.Fatalf("fast product: %+v", p)
		}
	}

	// Receipt search finds the customer's receipts by phone, however typed.
	found, err := ss.Search(ctx, sales.Range{From: start, To: end}, phone[:4]+" "+phone[4:8], 10, 0)
	if err != nil || len(found) != 2 {
		t.Fatalf("search by phone: %d %v", len(found), err)
	}
	if err := ss.RecordCopy(ctx, found[0].ID, ann, "customer asked"); err != nil {
		t.Fatal(err)
	}
	copies, err := ss.Copies(ctx, found[0].ID)
	if err != nil || len(copies) != 1 || copies[0].Reason != "customer asked" {
		t.Fatalf("copies: %+v %v", copies, err)
	}

	// The archive check: older receipts need the plan's archive.
	h := sales.NewHandler(ss).WithArchiveCheck(func() bool { return false })
	req := httptest.NewRequest("GET", "/sales?from="+time.Now().AddDate(0, 0, -30).UTC().Format(time.RFC3339), nil)
	req = req.WithContext(auth.WithPrincipal(req.Context(), auth.Principal{UserID: ann, Role: auth.RoleManager}))
	rec := httptest.NewRecorder()
	httpx.HandlerFunc(h.List).ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("30-day receipt list on a plan without the archive: %d", rec.Code)
	}
}
