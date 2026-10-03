package products

import (
	"context"
	"errors"
	"net/http"
	"os"
	"testing"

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
