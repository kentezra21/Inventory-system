package products

import (
	"context"
	"errors"
	"net/http"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// Integration test: runs only when TEST_DATABASE_URL points at a disposable
// Postgres database, e.g. the one from docker compose.
func newTestStore(t *testing.T) *Store {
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
	return NewStore(pool)
}

func TestStoreBarcodeLinking(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	suffix := uuid.NewString()[:8]
	code := "TEST" + suffix

	in := CreateInput{SKU: "SKU-" + suffix, Name: "Test product", PriceCents: 250, Barcodes: []string{code}}
	if err := in.Normalize(); err != nil {
		t.Fatal(err)
	}
	created, err := s.Create(ctx, in)
	if err != nil {
		t.Fatal(err)
	}

	got, err := s.ByBarcode(ctx, code)
	if err != nil {
		t.Fatal(err)
	}
	if got.ID != created.ID {
		t.Fatalf("barcode resolved to %v, want %v", got.ID, created.ID)
	}

	// The same barcode cannot be assigned to a second product.
	in2 := CreateInput{SKU: "SKU2-" + suffix, Name: "Other", PriceCents: 1, Barcodes: []string{code}}
	_ = in2.Normalize()
	_, err = s.Create(ctx, in2)
	var apiErr *httpx.Error
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusConflict {
		t.Fatalf("want conflict, got %v", err)
	}

	if _, err := s.RemoveBarcode(ctx, created.ID, code); err != nil {
		t.Fatal(err)
	}
	if _, err := s.ByBarcode(ctx, code); !errors.As(err, &apiErr) || apiErr.Status != http.StatusNotFound {
		t.Fatalf("want not found after removal, got %v", err)
	}
}

func TestCatalogChanges(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	defer func(d time.Duration) { settleDelay = d }(settleDelay)
	settleDelay = 0

	var start time.Time
	if err := s.pool.QueryRow(ctx, `SELECT now() - interval '1 millisecond'`).Scan(&start); err != nil {
		t.Fatal(err)
	}
	mine := map[uuid.UUID]bool{}
	var ids []uuid.UUID
	for i := range 3 {
		suffix := uuid.NewString()[:8]
		in := CreateInput{SKU: "SYNC-" + suffix, Name: "Synced " + suffix, PriceCents: int64(100 + i)}
		_ = in.Normalize()
		p, err := s.Create(ctx, in)
		if err != nil {
			t.Fatal(err)
		}
		mine[p.ID] = true
		ids = append(ids, p.ID)
	}

	// Page through one at a time; other tests may add products meanwhile.
	drain := func(c Cursor) (map[uuid.UUID]CatalogItem, Cursor) {
		seen := map[uuid.UUID]CatalogItem{}
		for {
			page, err := s.Changes(ctx, c, 1)
			if err != nil {
				t.Fatal(err)
			}
			if len(page.Items) > 1 {
				t.Fatalf("page has %d items, want at most 1", len(page.Items))
			}
			for _, it := range page.Items {
				if mine[it.ID] {
					seen[it.ID] = it
				}
			}
			if c, err = ParseCursor(page.NextCursor); err != nil {
				t.Fatal(err)
			}
			if !page.HasMore {
				return seen, c
			}
		}
	}
	seen, cursor := drain(Cursor{UpdatedAt: start})
	if len(seen) != 3 {
		t.Fatalf("first sync saw %d of 3 products", len(seen))
	}

	// Nothing changed: the next sync is empty. Then a delete comes through.
	if seen, _ := drain(cursor); len(seen) != 0 {
		t.Fatalf("unchanged catalog resent %d products", len(seen))
	}
	if _, err := s.pool.Exec(ctx, `UPDATE products SET deleted_at = now() WHERE id = $1`, ids[0]); err != nil {
		t.Fatal(err)
	}
	seen, _ = drain(cursor)
	if len(seen) != 1 || !seen[ids[0]].Deleted {
		t.Fatalf("after delete got %+v, want only %v marked deleted", seen, ids[0])
	}

	if _, err := ParseCursor("not-a-cursor"); err == nil {
		t.Fatal("bad cursor accepted")
	}
}
