package inventory

import (
	"context"
	"errors"
	"net/http"
	"os"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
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

func seedProduct(t *testing.T, pool *pgxpool.Pool, trackStock bool, reorder float64) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	sku := "INV-" + uuid.NewString()[:8]
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO products (sku, name, price_cents, track_stock, reorder_level) VALUES ($1, $1, 100, $2, $3) RETURNING id`,
		sku, trackStock, reorder).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func seedUser(t *testing.T, pool *pgxpool.Pool) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO users (email, name, password_hash, role) VALUES ($1, 'Stock Tester', 'x', 'stock_clerk') RETURNING id`,
		uuid.NewString()+"@test.local").Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func wantStatus(t *testing.T, err error, status int) {
	t.Helper()
	var apiErr *httpx.Error
	if !errors.As(err, &apiErr) || apiErr.Status != status {
		t.Fatalf("got %v, want HTTP %d", err, status)
	}
}

func TestStoreReceiveAdjustAndLevels(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := seedUser(t, pool)
	p := seedProduct(t, pool, true, 5)

	ms, err := s.Record(ctx, user, BatchInput{Type: TypeReceive, Note: "PO-1", Items: []ItemInput{{ProductID: p, Quantity: f(12)}}})
	if err != nil {
		t.Fatal(err)
	}
	if ms[0].Delta != 12 || ms[0].QtyAfter != 12 || ms[0].UserName == nil || *ms[0].UserName != "Stock Tester" {
		t.Fatalf("unexpected receive movement: %+v", ms[0])
	}

	ms, err = s.Record(ctx, user, BatchInput{Type: TypeAdjust, Items: []ItemInput{{ProductID: p, Delta: f(-2.5)}}})
	if err != nil {
		t.Fatal(err)
	}
	if ms[0].QtyAfter != 9.5 {
		t.Fatalf("after delta: got %v, want 9.5", ms[0].QtyAfter)
	}

	// A stock-take sets the absolute count; the delta is worked out.
	ms, err = s.Record(ctx, user, BatchInput{Type: TypeAdjust, Note: "count", Items: []ItemInput{{ProductID: p, Counted: f(4)}}})
	if err != nil {
		t.Fatal(err)
	}
	if ms[0].Delta != -5.5 || ms[0].QtyAfter != 4 {
		t.Fatalf("after count: got delta %v qty %v", ms[0].Delta, ms[0].QtyAfter)
	}

	// Can't go below zero by hand.
	_, err = s.Record(ctx, user, BatchInput{Type: TypeAdjust, Items: []ItemInput{{ProductID: p, Delta: f(-10)}}})
	wantStatus(t, err, http.StatusBadRequest)

	// History is newest first with a running total.
	hist, err := s.Movements(ctx, MovementParams{ProductID: &p, Limit: 10})
	if err != nil {
		t.Fatal(err)
	}
	if len(hist) != 3 || hist[0].QtyAfter != 4 || hist[1].QtyAfter != 9.5 || hist[2].QtyAfter != 12 {
		t.Fatalf("unexpected history: %+v", hist)
	}

	// 4 on hand with a reorder level of 5 is low.
	levels, sum, _, err := s.Levels(ctx, LevelParams{Status: "low", Limit: 200})
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, l := range levels {
		if l.ProductID == p {
			found = l.Qty == 4 && l.ReorderLevel == 5
		}
	}
	if !found || sum.Low < 1 || sum.Tracked < 1 {
		t.Fatalf("product missing from low stock: found=%v summary=%+v", found, sum)
	}
}

func TestStoreBatchIsAtomic(t *testing.T) {
	s, pool := newTestStore(t)
	ctx := context.Background()
	user := seedUser(t, pool)
	good := seedProduct(t, pool, true, 0)
	untracked := seedProduct(t, pool, false, 0)

	_, err := s.Record(ctx, user, BatchInput{Type: TypeReceive, Items: []ItemInput{
		{ProductID: good, Quantity: f(5)},
		{ProductID: untracked, Quantity: f(5)},
	}})
	wantStatus(t, err, http.StatusBadRequest)

	hist, err := s.Movements(ctx, MovementParams{ProductID: &good, Limit: 10})
	if err != nil {
		t.Fatal(err)
	}
	if len(hist) != 0 {
		t.Fatalf("failed batch left %d movements behind", len(hist))
	}

	_, err = s.Record(ctx, user, BatchInput{Type: TypeReceive, Items: []ItemInput{{ProductID: uuid.New(), Quantity: f(1)}}})
	wantStatus(t, err, http.StatusBadRequest)
}
