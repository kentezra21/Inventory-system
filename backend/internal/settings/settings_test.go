package settings

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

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

func TestValidate(t *testing.T) {
	r := Receipt{ShopName: "  Duka Bora ", Address: "Moi Ave\r\nNairobi", Footer: "Karibu"}
	if err := r.Validate(); err != nil {
		t.Fatal(err)
	}
	if r.ShopName != "Duka Bora" || r.Address != "Moi Ave\nNairobi" {
		t.Fatalf("not cleaned: %+v", r)
	}
	for _, bad := range []Receipt{
		{ShopName: strings.Repeat("x", 61)},
		{Phone: "0712\n345"},
		{Footer: strings.Repeat("y", 301)},
	} {
		if err := bad.Validate(); err == nil {
			t.Fatalf("expected an error for %+v", bad)
		}
	}
}

func TestReceiptSettings(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	if _, err := pool.Exec(ctx, `DELETE FROM shop_settings WHERE key = 'receipt'`); err != nil {
		t.Fatal(err)
	}
	var mgr uuid.UUID
	if err := pool.QueryRow(ctx,
		`INSERT INTO users (email, name, password_hash, role) VALUES ($1, 'Manager', 'x', 'manager') RETURNING id`,
		uuid.NewString()+"@test.local").Scan(&mgr); err != nil {
		t.Fatal(err)
	}
	h := NewHandler(NewStore(pool))
	call := func(method, body string) (int, Receipt) {
		req := httptest.NewRequest(method, "/settings/receipt", strings.NewReader(body))
		req = req.WithContext(auth.WithPrincipal(req.Context(), auth.Principal{UserID: mgr, Role: auth.RoleManager}))
		rec := httptest.NewRecorder()
		fn := h.GetReceipt
		if method == http.MethodPut {
			fn = h.PutReceipt
		}
		httpx.HandlerFunc(fn).ServeHTTP(rec, req)
		var out Receipt
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return rec.Code, out
	}

	if code, r := call(http.MethodGet, ""); code != http.StatusOK || r != (Receipt{}) {
		t.Fatalf("empty before set: %d %+v", code, r)
	}
	code, r := call(http.MethodPut, `{"shop_name":" Duka Bora ","address":"Moi Avenue","phone":"0712 345 678","tax_pin":"P051234567X","footer":"Karibu tena"}`)
	if code != http.StatusOK || r.ShopName != "Duka Bora" {
		t.Fatalf("put: %d %+v", code, r)
	}
	if code, r := call(http.MethodGet, ""); code != http.StatusOK || r.TaxPIN != "P051234567X" || r.Footer != "Karibu tena" {
		t.Fatalf("get after put: %d %+v", code, r)
	}
	if code, _ := call(http.MethodPut, `{"shop_name":"`+strings.Repeat("x", 61)+`"}`); code != http.StatusBadRequest {
		t.Fatalf("too long: %d", code)
	}
	if code, _ := call(http.MethodPut, `{"logo":"x"}`); code != http.StatusBadRequest {
		t.Fatalf("unknown field: %d", code)
	}
}
