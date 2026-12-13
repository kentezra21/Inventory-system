package telemetry

import (
	"bytes"
	"context"
	"encoding/json"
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
	"github.com/kentezra21/inventory-system/backend/internal/license"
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

func user(t *testing.T, pool *pgxpool.Pool) uuid.UUID {
	t.Helper()
	var id uuid.UUID
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO users (email, name, password_hash, role) VALUES ($1, 'Telemetry Tester', 'x', 'cashier') RETURNING id`,
		uuid.NewString()+"@test.local").Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func report(t *testing.T, h *Handler, who uuid.UUID, in any) int {
	t.Helper()
	b, _ := json.Marshal(in)
	req := httptest.NewRequest(http.MethodPost, "/telemetry", bytes.NewReader(b))
	req = req.WithContext(auth.WithPrincipal(req.Context(), auth.Principal{UserID: who, Role: auth.RoleCashier}))
	rec := httptest.NewRecorder()
	httpx.HandlerFunc(h.Report).ServeHTTP(rec, req)
	return rec.Code
}

func TestReportsReachTheControlPlaneOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	store := NewStore(pool)
	h := NewHandler(store)
	who := user(t, pool)

	// Clear anything other tests left unshipped, so this test sees only its own.
	if _, err := pool.Exec(ctx, `UPDATE telemetry_events SET shipped_at = now() WHERE shipped_at IS NULL`); err != nil {
		t.Fatal(err)
	}

	future := time.Now().Add(24 * time.Hour)
	if code := report(t, h, who, ReportInput{App: AppPOS, Ping: true, Events: []Event{
		{Kind: KindNetwork, Message: "  Connection refused  ", Count: 3, LastAt: future},
		{Kind: KindException, Message: "Null check operator used on a null value"},
	}}); code != http.StatusAccepted {
		t.Fatalf("report: %d", code)
	}
	if code := report(t, h, who, ReportInput{App: "till"}); code == http.StatusAccepted {
		t.Fatal("unknown app accepted")
	}
	if code := report(t, h, who, ReportInput{App: AppPOS, Events: []Event{{Kind: "oops", Message: "x"}}}); code == http.StatusAccepted {
		t.Fatal("unknown kind accepted")
	}

	usage, err := store.Usage(ctx, time.Now())
	if err != nil || usage.ActivePOS < 1 || usage.TodayPOS < 1 {
		t.Fatalf("usage: %+v %v", usage, err)
	}

	// A control plane that fails once, then accepts.
	var got []Heartbeat
	fail := true
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer dkf_test" || r.URL.Path != "/control/v1/ingest/heartbeat" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if fail {
			fail = false
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		var hb Heartbeat
		_ = json.NewDecoder(r.Body).Decode(&hb)
		got = append(got, hb)
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "entitlement": license.Signed{Payload: "p", Signature: "s"}})
	}))
	defer srv.Close()
	lic := &fakeLicensing{}
	rep := NewReporter(srv.URL, "dkf_test", "9.9.9", pool, store, lic)

	if err := rep.Send(ctx); err == nil {
		t.Fatal("expected the first send to fail")
	}
	if err := rep.Send(ctx); err != nil {
		t.Fatal(err)
	}
	if err := rep.Send(ctx); err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 || len(got[0].Events) != 2 || len(got[1].Events) != 0 {
		t.Fatalf("events should go once, after the failed attempt: %+v", got)
	}
	first := got[0]
	if lic.saved != 2 || first.Devices != 2 || first.License != "grace" {
		t.Fatalf("entitlements should be handed to the license manager: saved %d, %+v", lic.saved, first)
	}
	if !first.DBOK || first.Version != "9.9.9" || first.Usage.ActivePOS < 1 {
		t.Fatalf("heartbeat: %+v", first)
	}
	byKind := map[Kind]Event{}
	for _, e := range first.Events {
		byKind[e.Kind] = e
	}
	if n := byKind[KindNetwork]; n.Message != "Connection refused" || n.Count != 3 || n.LastAt.After(time.Now()) {
		t.Fatalf("network event should be trimmed and clamped: %+v", n)
	}
}

// fakeLicensing counts the entitlements the reporter passes on.
type fakeLicensing struct{ saved int }

func (f *fakeLicensing) State() license.State {
	return license.State{Billing: license.BillingGrace}
}
func (f *fakeLicensing) Save(context.Context, license.Signed) error { f.saved++; return nil }
func (f *fakeLicensing) DeviceCount(context.Context) (int, error)   { return 2, nil }
func (f *fakeLicensing) Persist(context.Context)                    {}

func TestUserReportsAreAKind(t *testing.T) {
	for _, k := range []Kind{KindNetwork, KindException, KindReport} {
		if !k.Valid() {
			t.Errorf("%q should be valid", k)
		}
	}
	if Kind("other").Valid() {
		t.Error("an unknown kind was accepted")
	}
}
