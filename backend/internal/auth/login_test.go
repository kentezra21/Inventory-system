package auth

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

func TestLoginLimits(t *testing.T) {
	now := time.Now()

	l := newLoginLimits()
	for range 8 {
		l.fail("ip1", "cashier@shop.test", now)
	}
	if !l.blocked("ip1", "cashier@shop.test", now) {
		t.Fatal("not blocked after 8 failures for one account from one address")
	}
	if l.blocked("ip1", "owner@shop.test", now) {
		t.Fatal("one cashier's typos locked another account on the same connection")
	}
	l.succeeded("ip1", "cashier@shop.test")
	if l.blocked("ip1", "cashier@shop.test", now) {
		t.Fatal("still blocked after signing in")
	}

	l = newLoginLimits()
	for i := range 30 {
		l.fail(fmt.Sprint("ip", i), "owner@shop.test", now)
	}
	if !l.blocked("ip-new", "owner@shop.test", now) {
		t.Fatal("guessing one account from many addresses isn't limited")
	}

	l = newLoginLimits()
	for i := range 60 {
		l.fail("ip1", fmt.Sprintf("user%d@shop.test", i), now)
	}
	if !l.blocked("ip1", "someone@shop.test", now) {
		t.Fatal("trying many accounts from one address isn't limited")
	}
	if l.blocked("ip1", "someone@shop.test", now.Add(16*time.Minute)) {
		t.Fatal("still blocked after the window")
	}
}

func TestAttemptLimiterDropsExpiredKeys(t *testing.T) {
	l, now := newAttemptLimiter(8), time.Now()
	for i := range limiterKeys {
		l.fail(fmt.Sprint("old", i), now)
	}
	l.fail("new", now.Add(16*time.Minute))
	if len(l.fails) != 1 {
		t.Fatalf("holds %d keys, want only the new one", len(l.fails))
	}
}

// The limit is checked before the database, so a blocked guess costs nothing.
func TestLoginRefusedWhenLimited(t *testing.T) {
	h := NewHandler(nil, nil, time.Hour)
	for range 8 {
		h.logins.fail("192.0.2.7", "owner@shop.test", time.Now())
	}
	req := httptest.NewRequest(http.MethodPost, "/auth/login",
		strings.NewReader(`{"email":" Owner@Shop.test ","password":"guess"}`))
	req.RemoteAddr = "192.0.2.7:51000"
	rec := httptest.NewRecorder()
	httpx.ClientIPFrom("")(httpx.HandlerFunc(h.Login)).ServeHTTP(rec, req)
	if rec.Code != http.StatusTooManyRequests || !strings.Contains(rec.Body.String(), "rate_limited") {
		t.Fatalf("got %d %s, want 429 rate_limited", rec.Code, rec.Body)
	}
}
