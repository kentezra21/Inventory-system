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
	for token, user := range map[string]uuid.UUID{
		"owner-phone":   newUser("owner", true),
		"manager-phone": newUser("manager", true),
		"cashier-phone": newUser("cashier", true),
		"gone-phone":    newUser("manager", false),
		"stale-phone":   newUser("admin", true),
	} {
		if err := s.Register(ctx, user, token, "android"); err != nil {
			t.Fatal(err)
		}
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
	if left, _ := s.Recipients(ctx); slices.Contains(left, "stale-phone") {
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
