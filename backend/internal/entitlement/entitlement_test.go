package entitlement

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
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
	// Tests share one license row and device table; start clean.
	if _, err := pool.Exec(context.Background(), `DELETE FROM license; DELETE FROM capture_devices`); err != nil {
		t.Fatal(err)
	}
	return pool
}

var nairobi = time.FixedZone("EAT", 3*3600)

func entitlement(plan license.Plan, paidUntil string) license.Entitlement {
	f, n := license.Defaults(plan)
	return license.Entitlement{Version: 1, InstallationID: "shop-1", Plan: plan, Features: f, MaxCaptureDevices: n,
		PaidUntil: paidUntil, GraceDays: 7, Support: "Call 0700 000 000", IssuedAt: time.Now().UTC()}
}

func TestEntitlementsVerifyPersistAndResistTampering(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	pub, priv, _ := ed25519.GenerateKey(nil)

	m := NewManager(pool, pub, nairobi)
	if s := m.State(); s.Plan != license.PlanBasic || s.Verified || s.Locked {
		t.Fatalf("before any entitlement a managed shop runs on Basic, unlocked: %+v", s)
	}
	signed, _ := license.Sign(entitlement(license.PlanPro, "2099-01-01"), priv)
	if err := m.Save(ctx, signed); err != nil {
		t.Fatal(err)
	}
	if s := m.State(); s.Plan != license.PlanPro || !s.Verified || !s.Has(license.FeatureCharts) {
		t.Fatalf("after save: %+v", s)
	}

	// A restart reads it back.
	again := NewManager(pool, pub, nairobi)
	if err := again.Load(ctx); err != nil || again.State().Plan != license.PlanPro {
		t.Fatalf("reload: %+v %v", again.State(), err)
	}

	// An entitlement signed by anyone else is refused, and editing the stored
	// one makes the shop fall back to Basic rather than unlocking anything.
	_, otherKey, _ := ed25519.GenerateKey(nil)
	forged, _ := license.Sign(entitlement(license.PlanPro, "2099-01-01"), otherKey)
	if err := m.Save(ctx, forged); err != license.ErrBadSignature {
		t.Fatalf("forged entitlement: %v", err)
	}
	if _, err := pool.Exec(ctx, `UPDATE license SET signature = $1`, forged.Signature); err != nil {
		t.Fatal(err)
	}
	edited := NewManager(pool, pub, nairobi)
	if err := edited.Load(ctx); err != nil || edited.State().Plan != license.PlanBasic {
		t.Fatalf("tampered row should be ignored: %+v %v", edited.State(), err)
	}

	// Unmanaged shops (no control plane) run with everything on.
	if s := NewManager(pool, nil, nairobi).State(); s.Plan != license.PlanUnmanaged || s.Managed || s.MaxCaptureDevices != 0 {
		t.Fatalf("unmanaged: %+v", s)
	}
}

func TestSettingTheClockBackDoesNotUnlock(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	pub, priv, _ := ed25519.GenerateKey(nil)
	m := NewManager(pool, pub, nairobi)

	real := time.Date(2026, 12, 20, 9, 0, 0, 0, nairobi)
	m.now = func() time.Time { return real }
	e := entitlement(license.PlanBasic, "2026-12-01") // grace ended 8 Dec
	e.IssuedAt = real.Add(-24 * time.Hour)
	signed, _ := license.Sign(e, priv)
	if err := m.Save(ctx, signed); err != nil {
		t.Fatal(err)
	}
	if s := m.State(); !s.Locked || s.Billing != license.BillingLocked {
		t.Fatalf("should be locked: %+v", s)
	}

	// The shop sets its clock back to November: still locked, both now and
	// after a restart.
	m.now = func() time.Time { return time.Date(2026, 11, 20, 9, 0, 0, 0, nairobi) }
	if !m.State().Locked {
		t.Fatal("clock rollback unlocked the shop")
	}
	m.saved = time.Time{}
	m.Persist(ctx)
	restarted := NewManager(pool, pub, nairobi)
	restarted.now = m.now
	if err := restarted.Load(ctx); err != nil || !restarted.State().Locked {
		t.Fatalf("clock rollback across a restart unlocked the shop: %+v %v", restarted.State(), err)
	}

	// A payment (new entitlement) unlocks at once.
	e.PaidUntil, e.IssuedAt = "2027-01-20", real
	signed, _ = license.Sign(e, priv)
	if err := m.Save(ctx, signed); err != nil || m.State().Locked {
		t.Fatalf("payment should unlock: %+v %v", m.State(), err)
	}
}

func TestLockAndDeviceLimitAreEnforced(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	pub, priv, _ := ed25519.GenerateKey(nil)
	m := NewManager(pool, pub, nairobi)
	h := NewHandler(m)
	manager := auth.Principal{UserID: uuid.New(), Role: auth.RoleManager}
	if _, err := pool.Exec(ctx, `INSERT INTO users (id, email, name, password_hash, role) VALUES ($1, $2, 'M', 'x', 'manager')`,
		manager.UserID, manager.UserID.String()+"@test.local"); err != nil {
		t.Fatal(err)
	}

	r := chi.NewRouter()
	r.Use(func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			next.ServeHTTP(w, r.WithContext(auth.WithPrincipal(r.Context(), manager)))
		})
	})
	ok := func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }
	r.With(RequireUnlocked(m)).Post("/sales", ok)
	r.With(RequireCaptureDevice(m)).Post("/inventory/movements", ok)
	r.Method(http.MethodPost, "/devices", httpx.HandlerFunc(h.Claim))
	r.Method(http.MethodDelete, "/devices/{id}", httpx.HandlerFunc(h.Release))
	call := func(method, path, device, body string) int {
		req := httptest.NewRequest(method, path, bytes.NewBufferString(body))
		if device != "" {
			req.Header.Set(DeviceHeader, device)
		}
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		return rec.Code
	}

	save := func(e license.Entitlement) {
		t.Helper()
		signed, _ := license.Sign(e, priv)
		if err := m.Save(ctx, signed); err != nil {
			t.Fatal(err)
		}
	}

	// Basic: one scanning device.
	save(entitlement(license.PlanBasic, ""))
	if code := call("POST", "/inventory/movements", "till-phone-0001", ""); code != http.StatusForbidden {
		t.Fatalf("unregistered device entered stock: %d", code)
	}
	if code := call("POST", "/devices", "till-phone-0001", `{"name":"Back office phone"}`); code != http.StatusOK {
		t.Fatalf("claim: %d", code)
	}
	if code := call("POST", "/inventory/movements", "till-phone-0001", ""); code != http.StatusNoContent {
		t.Fatalf("registered device refused: %d", code)
	}
	if code := call("POST", "/devices", "office-pc-00002", `{"name":"Office PC"}`); code != http.StatusConflict {
		t.Fatalf("second device on Basic: %d", code)
	}
	// Re-registering the same device doesn't take another slot.
	if code := call("POST", "/devices", "till-phone-0001", `{"name":"Renamed"}`); code != http.StatusOK {
		t.Fatalf("re-claim: %d", code)
	}

	// Pro: four.
	save(entitlement(license.PlanPro, ""))
	if code := call("POST", "/devices", "office-pc-00002", `{"name":"Office PC"}`); code != http.StatusOK {
		t.Fatalf("second device on Pro: %d", code)
	}
	if n, _ := m.DeviceCount(ctx); n != 2 {
		t.Fatalf("devices: %d", n)
	}
	if code := call("DELETE", "/devices/office-pc-00002", "", ""); code != http.StatusNoContent {
		t.Fatalf("release: %d", code)
	}

	// Sales work until the subscription locks, then answer 402.
	if code := call("POST", "/sales", "", ""); code != http.StatusNoContent {
		t.Fatalf("sale while paid: %d", code)
	}
	locked := entitlement(license.PlanPro, "2020-01-01")
	save(locked)
	if code := call("POST", "/sales", "", ""); code != http.StatusPaymentRequired {
		t.Fatalf("sale while locked: %d", code)
	}
	locked.PaidUntil, locked.Suspended = "", true
	save(locked)
	if code := call("POST", "/sales", "", ""); code != http.StatusPaymentRequired {
		t.Fatalf("sale while suspended: %d", code)
	}
}
