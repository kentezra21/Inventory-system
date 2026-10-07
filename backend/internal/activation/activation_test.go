package activation

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/entitlement"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// testPool uses a database of its own: these tests replace the shop's single
// license row, which other packages' tests use at the same time.
func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	raw := os.Getenv("TEST_DATABASE_URL")
	if raw == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	admin, err := db.Connect(ctx, raw)
	if err != nil {
		t.Fatal(err)
	}
	_, err = admin.Exec(ctx, `CREATE DATABASE inventory_test_activation`)
	admin.Close()
	if err != nil && !strings.Contains(err.Error(), "already exists") {
		t.Fatal(err)
	}
	u, _ := url.Parse(raw)
	u.Path = "/inventory_test_activation"
	if err := db.Migrate(u.String()); err != nil {
		t.Fatal(err)
	}
	pool, err := db.Connect(ctx, u.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(ctx, `DELETE FROM control_link; DELETE FROM license`); err != nil {
		t.Fatal(err)
	}
	return pool
}

// fakeControl answers /activate for one code, and heartbeats for the tokens
// it has issued and not revoked.
type fakeControl struct {
	key       ed25519.PrivateKey
	code      string
	mu        sync.Mutex
	issued    []string
	revoked   map[string]bool
	heartbeat int
}

func (f *fakeControl) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/control/v1/activate":
		var in struct{ Code string }
		_ = json.NewDecoder(r.Body).Decode(&in)
		if in.Code != f.code {
			_ = httpx.JSON(w, http.StatusBadRequest, map[string]any{"error": &httpx.Error{Code: "invalid_code", Message: "That sign-up code isn't right."}})
			return
		}
		e := license.Entitlement{Version: 1, InstallationID: "inst-1", Plan: license.PlanPro, IssuedAt: time.Now().UTC()}
		e.Features, e.MaxCaptureDevices = license.Defaults(license.PlanPro)
		signed, _ := license.Sign(e, f.key)
		f.mu.Lock()
		token := "dkf_" + uuid.NewString()
		f.issued = append(f.issued, token)
		f.mu.Unlock()
		_ = httpx.JSON(w, http.StatusOK, map[string]any{
			"installation_id": uuid.New(), "name": "Duka Bora", "token": token,
			"public_key": publicKey(f.key), "entitlement": signed,
		})
	case "/control/v1/ingest/heartbeat":
		token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		f.mu.Lock()
		f.heartbeat++
		gone := f.revoked[token]
		f.mu.Unlock()
		if gone {
			_ = httpx.JSON(w, http.StatusUnauthorized, map[string]any{"error": &httpx.Error{Code: "unknown_installation"}})
			return
		}
		_ = httpx.JSON(w, http.StatusOK, map[string]any{"ok": true})
	default:
		http.NotFound(w, r)
	}
}

func publicKey(k ed25519.PrivateKey) string {
	b, _ := json.Marshal([]byte(k.Public().(ed25519.PublicKey)))
	return strings.Trim(string(b), `"`)
}

func TestActivateWithSignupCode(t *testing.T) {
	pool := testPool(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	_, priv, _ := ed25519.GenerateKey(nil)
	fake := &fakeControl{key: priv, code: "K7QM-4XPT-9HDW", revoked: map[string]bool{}}
	srv := httptest.NewServer(fake)
	defer srv.Close()

	lic := entitlement.NewManager(pool, nil, time.UTC)
	reports := make(chan string, 10)
	var revoke func()
	svc := New(pool, lic, srv.URL, "", nil, "test", func(ctx context.Context, token string, revoked func()) {
		revoke = revoked
		reports <- token
		<-ctx.Done()
	})
	if err := svc.Start(ctx); err != nil {
		t.Fatal(err)
	}

	// Before activation the till and dashboard are locked.
	if s := lic.State(); !s.Locked || s.Billing != license.BillingNotActivated {
		t.Fatalf("before activation: %+v", s)
	}
	if st, _ := svc.Status(ctx); st.State != "needs_activation" {
		t.Fatalf("status: %+v", st)
	}

	// A wrong code passes the control plane's message through.
	_, err := svc.Activate(ctx, uuid.Nil, "AAAA-AAAA-AAAA")
	if e, ok := err.(*httpx.Error); !ok || e.Code != "invalid_code" || e.Status != http.StatusBadRequest {
		t.Fatalf("wrong code: %v", err)
	}

	st, err := svc.Activate(ctx, uuid.Nil, fake.code)
	if err != nil || st.State != "activated" || st.ShopName != "Duka Bora" {
		t.Fatalf("activate: %+v %v", st, err)
	}
	if s := lic.State(); s.Locked || s.Plan != license.PlanPro || !s.Verified {
		t.Fatalf("after activation: %+v", s)
	}
	select {
	case tok := <-reports:
		if tok != fake.issued[0] {
			t.Fatalf("reporting with %q", tok)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("heartbeats didn't start")
	}

	// After a restart the stored link reconnects with the same key.
	link, err := LoadLink(ctx, pool)
	if err != nil || link == nil || link.Token != fake.issued[0] {
		t.Fatalf("stored link: %+v %v", link, err)
	}
	pub, _ := license.ParsePublicKey(link.PublicKey)
	lic2 := entitlement.NewManager(pool, pub, time.UTC)
	if err := lic2.Load(ctx); err != nil {
		t.Fatal(err)
	}
	if s := lic2.State(); s.Plan != license.PlanPro || s.Locked {
		t.Fatalf("after restart: %+v", s)
	}

	// The control plane disowns the token (the shop moved to another
	// server): this one locks until activated again.
	revoke()
	if s := lic.State(); !s.Locked || s.Billing != license.BillingNotActivated {
		t.Fatalf("after revoke: %+v", s)
	}
	if link, _ := LoadLink(ctx, pool); link != nil {
		t.Fatal("link kept after revoke")
	}

	// A release build pins the key: a reply signed by another key is refused.
	_, other, _ := ed25519.GenerateKey(nil)
	pinned := New(pool, entitlement.NewManager(pool, other.Public().(ed25519.PublicKey), time.UTC), srv.URL, "", other.Public().(ed25519.PublicKey), "test", nil)
	if _, err := pinned.Activate(ctx, uuid.Nil, fake.code); err == nil || err.(*httpx.Error).Code != "control_mismatch" {
		t.Fatalf("foreign control plane accepted: %v", err)
	}
}

func TestUnreachableControlPlane(t *testing.T) {
	pool := testPool(t)
	svc := New(pool, entitlement.NewManager(pool, nil, time.UTC), "http://127.0.0.1:1", "", nil, "test", nil)
	_, err := svc.Activate(context.Background(), uuid.Nil, "K7QM-4XPT-9HDW")
	if e, ok := err.(*httpx.Error); !ok || e.Code != "control_unreachable" {
		t.Fatalf("got %v", err)
	}
}

func TestOfflineTooLongLocks(t *testing.T) {
	e := license.Entitlement{Version: 1, Plan: license.PlanPro, IssuedAt: time.Now().Add(-31 * 24 * time.Hour)}
	if s := e.Evaluate(time.Now(), time.UTC); !s.Locked || s.Billing != license.BillingOffline {
		t.Fatalf("a month without reaching Dukaflow: %+v", s)
	}
	e.IssuedAt = time.Now().Add(-29 * 24 * time.Hour)
	if s := e.Evaluate(time.Now(), time.UTC); s.Locked {
		t.Fatalf("29 days offline still works: %+v", s)
	}
}
