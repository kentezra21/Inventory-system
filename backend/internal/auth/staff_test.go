package auth

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/db"
)

func TestJoinCode(t *testing.T) {
	code, hash, hint, err := NewJoinCode()
	if err != nil {
		t.Fatal(err)
	}
	if len(code) != 9 || code[4] != '-' || hint != code[5:] {
		t.Fatalf("code %q hint %q", code, hint)
	}
	for _, r := range strings.ReplaceAll(code, "-", "") {
		if !strings.ContainsRune(joinAlphabet, r) {
			t.Fatalf("code %q has %q, outside the alphabet", code, r)
		}
	}
	typed := strings.ToLower(code[:4]) + " " + code[5:]
	if HashRefreshToken(NormalizeJoinCode(typed)) != hash {
		t.Fatal("a code typed in lower case with a space doesn't match")
	}
}

func TestJoinLimiter(t *testing.T) {
	l := newAttemptLimiter(8)
	now := time.Now()
	for range 8 {
		l.fail("ip", now)
	}
	if !l.blocked("ip", now) {
		t.Fatal("not blocked after 8 failures")
	}
	if l.blocked("other", now) || l.blocked("ip", now.Add(16*time.Minute)) {
		t.Fatal("blocked another address, or after the window")
	}
}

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

func newManager(t *testing.T, s *Store) User {
	t.Helper()
	u, err := s.CreateUser(context.Background(), uuid.NewString()+"@test.local", "Manager", "password1", RoleManager)
	if err != nil {
		t.Fatal(err)
	}
	return u
}

func TestJoinAndStockAccess(t *testing.T) {
	s := newTestStore(t)
	ctx, now := context.Background(), time.Now()
	mgr := newManager(t, s)

	_, hash, hint, _ := NewJoinCode()
	if _, err := s.CreateInvite(ctx, hash, hint, RoleCashier, false, mgr.ID, now); err != nil {
		t.Fatal(err)
	}
	email := uuid.NewString() + "@test.local"
	u, err := s.Join(ctx, hash, email, "Wanjiru", "password1", now)
	if err != nil {
		t.Fatal(err)
	}
	if u.Role != RoleCashier || u.InventoryAccess || !u.Active {
		t.Fatalf("joined as %+v", u)
	}
	if _, err := s.Join(ctx, hash, uuid.NewString()+"@test.local", "Again", "password1", now); !errors.Is(err, ErrJoinCodeUsed) {
		t.Fatalf("second use: %v", err)
	}

	p := Principal{UserID: u.ID, Role: RoleCashier}
	if ok, _ := s.HasStockAccess(ctx, p); ok {
		t.Fatal("employee has stock access without Inventory access")
	}
	on := true
	if _, err := s.UpdateEmployee(ctx, RoleManager, u.ID, &on, nil, nil, 0); err != nil {
		t.Fatal(err)
	}
	if ok, _ := s.HasStockAccess(ctx, p); !ok {
		t.Fatal("employee has no stock access with Inventory access")
	}
	off := false
	if _, err := s.UpdateEmployee(ctx, RoleManager, u.ID, nil, &off, nil, 0); err != nil {
		t.Fatal(err)
	}
	if ok, _ := s.HasStockAccess(ctx, p); ok {
		t.Fatal("disabled employee still has stock access")
	}
	if _, err := s.UpdateEmployee(ctx, RoleManager, mgr.ID, nil, &off, nil, 0); !errors.Is(err, ErrNotAllowed) {
		t.Fatalf("a manager disabling a manager: %v", err)
	}
}

func TestScanningStaffShareSlots(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	mk := func(role Role) User {
		u, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Person", "password1", role)
		if err != nil {
			t.Fatal(err)
		}
		return u
	}
	a, b := mk(RoleCashier), mk(RoleCashier)
	// Other tests share this database and may leave devices registered.
	var base int
	if err := s.pool.QueryRow(ctx, `SELECT (SELECT count(*) FROM capture_devices) + (SELECT count(*) FROM users WHERE can_scan AND active)`).
		Scan(&base); err != nil {
		t.Fatal(err)
	}
	limit := base + 1
	on := true
	u, err := s.UpdateEmployee(ctx, RoleManager, a.ID, nil, nil, &on, limit)
	if err != nil || !u.CanScan {
		t.Fatalf("first scanner on a one free slot: %+v %v", u, err)
	}
	if _, err := s.UpdateEmployee(ctx, RoleManager, b.ID, nil, nil, &on, limit); !errors.Is(err, ErrScanLimit) {
		t.Fatalf("second scanner on a one free slot: %v", err)
	}
	// Someone who already scans can be saved again, and slots free up when scanning goes off.
	if _, err := s.UpdateEmployee(ctx, RoleManager, a.ID, nil, nil, &on, limit); err != nil {
		t.Fatalf("saving an existing scanner: %v", err)
	}
	off := false
	if _, err := s.UpdateEmployee(ctx, RoleManager, a.ID, nil, nil, &off, limit); err != nil {
		t.Fatal(err)
	}
	if _, err := s.UpdateEmployee(ctx, RoleManager, b.ID, nil, nil, &on, limit); err != nil {
		t.Fatalf("scanner after a slot freed: %v", err)
	}
	// Other tests share this database, so give the slot back.
	if _, err := s.UpdateEmployee(ctx, RoleManager, b.ID, nil, nil, &off, limit); err != nil {
		t.Fatal(err)
	}
}

func TestManagerJoinCode(t *testing.T) {
	s := newTestStore(t)
	ctx, now := context.Background(), time.Now()
	owner, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Owner", "password1", RoleOwner)
	if err != nil {
		t.Fatal(err)
	}

	_, hash, hint, _ := NewJoinCode()
	inv, err := s.CreateInvite(ctx, hash, hint, RoleManager, true, owner.ID, now)
	if err != nil {
		t.Fatal(err)
	}
	if inv.Role != RoleManager || inv.InventoryAccess {
		t.Fatalf("invite %+v", inv)
	}
	m, err := s.Join(ctx, hash, uuid.NewString()+"@test.local", "Akinyi", "password1", now)
	if err != nil {
		t.Fatal(err)
	}
	if m.Role != RoleManager {
		t.Fatalf("joined as %s", m.Role)
	}
	off := false
	if _, err := s.UpdateEmployee(ctx, RoleOwner, m.ID, nil, &off, nil, 0); err != nil {
		t.Fatalf("the owner disabling a manager: %v", err)
	}
	if _, err := s.UpdateEmployee(ctx, RoleAdmin, owner.ID, nil, &off, nil, 0); !errors.Is(err, ErrNotAllowed) {
		t.Fatalf("disabling the owner: %v", err)
	}
}

func TestCanManage(t *testing.T) {
	cases := []struct {
		by, target Role
		want       bool
	}{
		{RoleManager, RoleCashier, true},
		{RoleManager, RoleStockClerk, true},
		{RoleManager, RoleManager, false},
		{RoleOwner, RoleManager, true},
		{RoleAdmin, RoleManager, true},
		{RoleOwner, RoleOwner, false},
		{RoleAdmin, RoleAdmin, false},
		{RoleCashier, RoleCashier, false},
		{RoleStockClerk, RoleCashier, false},
	}
	for _, c := range cases {
		if got := CanManage(c.by, c.target); got != c.want {
			t.Errorf("CanManage(%s, %s) = %v", c.by, c.target, got)
		}
	}
}

func TestJoinRefusesExpiredCodeAndTakenEmail(t *testing.T) {
	s := newTestStore(t)
	ctx, now := context.Background(), time.Now()
	mgr := newManager(t, s)

	_, old, hint, _ := NewJoinCode()
	if _, err := s.CreateInvite(ctx, old, hint, RoleCashier, true, mgr.ID, now.Add(-8*24*time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Join(ctx, old, uuid.NewString()+"@test.local", "Late", "password1", now); !errors.Is(err, ErrJoinCodeExpired) {
		t.Fatalf("expired code: %v", err)
	}

	_, fresh, hint, _ := NewJoinCode()
	if _, err := s.CreateInvite(ctx, fresh, hint, RoleCashier, true, mgr.ID, now); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Join(ctx, fresh, strings.ToUpper(mgr.Email), "Copy", "password1", now); !errors.Is(err, ErrEmailTaken) {
		t.Fatalf("taken email: %v", err)
	}
	// The code wasn't used up by the failed attempt.
	u, err := s.Join(ctx, fresh, uuid.NewString()+"@test.local", "Otieno", "password1", now)
	if err != nil || !u.InventoryAccess {
		t.Fatalf("join after a failed attempt: %+v, %v", u, err)
	}
}
