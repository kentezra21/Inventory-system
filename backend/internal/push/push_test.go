package push

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

type plan struct{ state license.State }

func (p *plan) State() license.State { return p.state }

func proState() license.State {
	f, n := license.Defaults(license.PlanPro)
	return license.State{Entitlement: license.Entitlement{Plan: license.PlanPro, ShopName: "Duka Bora", Features: f,
		MaxCaptureDevices: n}, Billing: license.BillingActive}
}

// Integration test: runs only when TEST_DATABASE_URL points at a disposable
// database.
func TestRelaySendsLowStockToManagersPhones(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	if err := db.Migrate(url); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	pool, err := db.Connect(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(ctx, `DELETE FROM push_devices`); err != nil {
		t.Fatal(err)
	}
	newUser := func(role string, active bool) uuid.UUID {
		var id uuid.UUID
		if err := pool.QueryRow(ctx, `INSERT INTO users (email, name, password_hash, role, active)
			VALUES ($1, 'Push test', 'x', $2, $3) RETURNING id`, uuid.NewString()+"@test.local", role, active).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	s := NewStore(pool)
	for token, role := range map[string]string{
		"owner-phone": "owner", "manager-phone": "manager", "cashier-phone": "cashier", "stale-phone": "admin",
	} {
		if _, err := s.Register(ctx, newUser(role, true), auth.Role(role), token, "android", nil); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := s.Register(ctx, newUser("manager", false), auth.RoleManager, "gone-phone", "android", nil); err != nil {
		t.Fatal(err)
	}

	var mu sync.Mutex
	var got []Message
	control := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/control/v1/ingest/push" || r.Header.Get("Authorization") != "Bearer dkf_shop" {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		var m Message
		_ = json.NewDecoder(r.Body).Decode(&m)
		mu.Lock()
		got = append(got, m)
		mu.Unlock()
		_ = json.NewEncoder(w).Encode(Result{Configured: true, Sent: len(m.Tokens) - 1, Invalid: []string{"stale-phone"}})
	}))
	t.Cleanup(control.Close)

	lic := &plan{state: proState()}
	connected := func() (string, string) { return control.URL, "dkf_shop" }
	r := NewRelay(s, lic, connected)
	milk := events.Stock{ProductID: uuid.New(), Name: "Milk 500ml", Qty: 3, ReorderLevel: 5, Status: "low"}

	if err := r.Alert(ctx, milk); err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 {
		t.Fatalf("sent %d alerts, want 1", len(got))
	}
	tokens := slices.Sorted(slices.Values(got[0].Tokens))
	if !slices.Equal(tokens, []string{"manager-phone", "owner-phone", "stale-phone"}) {
		t.Fatalf("sent to %v: only active owners, admins and managers", tokens)
	}
	if got[0].Title != "Milk 500ml is running low" || got[0].Body != "Duka Bora: 3 left (reorder at 5)." {
		t.Fatalf("message %q / %q", got[0].Title, got[0].Body)
	}
	if got[0].Data["product_id"] != milk.ProductID.String() {
		t.Fatalf("data %v", got[0].Data)
	}

	// The same alert again soon is quiet; running out is news.
	if err := r.Alert(ctx, milk); err != nil || len(got) != 1 {
		t.Fatalf("repeat sent: %d %v", len(got), err)
	}
	milk.Status, milk.Qty = "out", 0
	if err := r.Alert(ctx, milk); err != nil || len(got) != 2 || got[1].Title != "Milk 500ml is out of stock" {
		t.Fatalf("out of stock: %d %v", len(got), err)
	}
	// The token Firebase rejected is forgotten.
	if left, _ := s.Recipients(ctx, KindStock); slices.Contains(left, "stale-phone") {
		t.Fatal("dead token kept")
	}

	// Basic plans, locked shops and unconnected shops send nothing.
	other := events.Stock{ProductID: uuid.New(), Name: "Bread", Qty: 1, ReorderLevel: 2, Status: "low"}
	basicF, _ := license.Defaults(license.PlanBasic)
	lic.state.Features = basicF
	_ = r.Alert(ctx, other)
	lic.state = proState()
	lic.state.Locked = true
	_ = r.Alert(ctx, other)
	lic.state = proState()
	r.conn = func() (string, string) { return control.URL, "" }
	_ = r.Alert(ctx, other)
	if len(got) != 2 {
		t.Fatalf("sent %d alerts, want still 2", len(got))
	}

	// Through the hub, as the server runs it.
	r.conn = connected
	hub := events.NewHub()
	runCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	go r.Run(runCtx, hub)
	time.Sleep(50 * time.Millisecond) // let it subscribe
	raw, _ := json.Marshal(other)
	hub.Broadcast(events.Event{Type: events.StockLow, Data: raw})
	deadline := time.Now().Add(5 * time.Second)
	for {
		mu.Lock()
		n := len(got)
		mu.Unlock()
		if n == 3 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the relay didn't send the hub's stock.low")
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func TestSalesMessage(t *testing.T) {
	day := time.Date(2026, 12, 20, 14, 5, 0, 0, time.UTC)
	one := salesMessage("Duka Bora", []events.Sale{{TotalCents: 45000, CashierName: "Grace"}}, 23, 1240000, day)
	if one.Title != "Sale 450.00 · Grace" || one.Body != "Duka Bora · Today: 23 sales, 12,400.00" ||
		one.Kind != KindSales || one.Tag != "sales-2026-12-20" {
		t.Fatalf("one sale: %+v", one)
	}
	many := salesMessage("", []events.Sale{{TotalCents: 100000}, {TotalCents: 25050}}, 1, 125050, day)
	if many.Title != "2 sales · 1,250.50" || many.Body != "Today: 1 sale, 1,250.50" {
		t.Fatalf("two sales: %+v", many)
	}
	offline := salesMessage("", []events.Sale{{TotalCents: 500, Offline: true}}, 1, 500, day)
	if offline.Title != "Sale 5.00 (made offline)" {
		t.Fatalf("offline: %q", offline.Title)
	}
	if money(123456789) != "1,234,567.89" || money(5) != "0.05" || money(-1000) != "-10.00" {
		t.Fatal("money format")
	}
}

// Integration test: runs only when TEST_DATABASE_URL points at a disposable
// database.
func TestSalesAlertsGroupedAndChosenPerPhone(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	if err := db.Migrate(url); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	pool, err := db.Connect(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(ctx, `DELETE FROM push_devices`); err != nil {
		t.Fatal(err)
	}
	newUser := func(role string) uuid.UUID {
		var id uuid.UUID
		if err := pool.QueryRow(ctx, `INSERT INTO users (email, name, password_hash, role)
			VALUES ($1, 'Sales test', 'x', $2) RETURNING id`, uuid.NewString()+"@test.local", role).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	s := NewStore(pool)
	owner, manager := newUser("owner"), newUser("manager")
	if on, err := s.Register(ctx, owner, auth.RoleOwner, "owner-phone", "android", nil); err != nil || !on {
		t.Fatalf("owner's phone: sales %v, %v; want on", on, err)
	}
	if on, _ := s.Register(ctx, manager, auth.RoleManager, "manager-phone", "android", nil); on {
		t.Fatal("manager's phone: sales on, want off by default")
	}
	// Registering again (the app does on every start) keeps the choice.
	yes := true
	if on, _ := s.Register(ctx, manager, auth.RoleManager, "manager-phone", "android", &yes); !on {
		t.Fatal("the manager turned sales on")
	}
	if on, _ := s.Register(ctx, manager, auth.RoleManager, "manager-phone", "android", nil); !on {
		t.Fatal("the manager's choice wasn't kept")
	}
	no := false
	_, _ = s.Register(ctx, owner, auth.RoleOwner, "owner-phone", "android", &no)
	if got, _ := s.Recipients(ctx, KindSales); !slices.Equal(got, []string{"manager-phone"}) {
		t.Fatalf("sales go to %v", got)
	}
	if got, _ := s.Recipients(ctx, KindStock); len(got) != 2 {
		t.Fatalf("stock goes to %v, want both phones", got)
	}

	var mu sync.Mutex
	var got []Message
	control := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var m Message
		_ = json.NewDecoder(r.Body).Decode(&m)
		mu.Lock()
		got = append(got, m)
		mu.Unlock()
		_ = json.NewEncoder(w).Encode(Result{Configured: true, Sent: len(m.Tokens)})
	}))
	t.Cleanup(control.Close)
	sent := func() []Message {
		mu.Lock()
		defer mu.Unlock()
		return slices.Clone(got)
	}
	r := NewRelay(s, &plan{state: proState()}, func() (string, string) { return control.URL, "dkf_shop" })
	r.SalesWindow = 300 * time.Millisecond

	// The first sale goes at once; the three after it wait for the window,
	// then go as one alert.
	r.queueSale(ctx, events.Sale{TotalCents: 45000, CashierName: "Grace"})
	time.Sleep(100 * time.Millisecond)
	if m := sent(); len(m) != 1 || m[0].Title != "Sale 450.00 · Grace" || m[0].Kind != KindSales {
		t.Fatalf("first sale: %+v", m)
	}
	for _, c := range []int64{100, 200, 300} {
		r.queueSale(ctx, events.Sale{TotalCents: c})
	}
	time.Sleep(100 * time.Millisecond)
	if n := len(sent()); n != 1 {
		t.Fatalf("%d alerts before the window passed, want 1", n)
	}
	time.Sleep(400 * time.Millisecond)
	m := sent()
	if len(m) != 2 || m[1].Title != "3 sales · 6.00" || !slices.Equal(m[1].Tokens, []string{"manager-phone"}) {
		t.Fatalf("grouped: %+v", m)
	}

	// Not on Basic.
	basic, _ := license.Defaults(license.PlanBasic)
	r.lic = &plan{state: license.State{Entitlement: license.Entitlement{Plan: license.PlanBasic, Features: basic}}}
	if err := r.Sales(ctx, []events.Sale{{TotalCents: 100}}); err != nil || len(sent()) != 2 {
		t.Fatalf("Basic sent a sales alert: %v", err)
	}
}
