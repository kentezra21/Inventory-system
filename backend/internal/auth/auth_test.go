package auth

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
)

const testSecret = "test-secret-test-secret-test-secret!"

func TestAccessTokenRoundTrip(t *testing.T) {
	ts := NewTokenService(testSecret, time.Minute)
	id := uuid.New()

	tok, exp, err := ts.IssueAccess(id, RoleManager)
	if err != nil {
		t.Fatal(err)
	}
	if time.Until(exp) <= 0 {
		t.Fatalf("expiry %v is not in the future", exp)
	}
	p, err := ts.ParseAccess(tok)
	if err != nil {
		t.Fatal(err)
	}
	if p.UserID != id || p.Role != RoleManager {
		t.Fatalf("got %+v", p)
	}
}

func TestAccessTokenRejectsExpiredAndForeign(t *testing.T) {
	ts := NewTokenService(testSecret, time.Minute)
	tok, _, _ := ts.IssueAccess(uuid.New(), RoleCashier)

	later := NewTokenService(testSecret, time.Minute)
	later.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	if _, err := later.ParseAccess(tok); err == nil {
		t.Fatal("expired token accepted")
	}

	other := NewTokenService("another-secret-another-secret-12345", time.Minute)
	if _, err := other.ParseAccess(tok); err == nil {
		t.Fatal("token signed with a different secret accepted")
	}
}

func TestRefreshTokenHash(t *testing.T) {
	raw, hash, err := NewRefreshToken()
	if err != nil {
		t.Fatal(err)
	}
	if raw == "" || hash != HashRefreshToken(raw) {
		t.Fatal("hash does not match raw token")
	}
}

func TestPassword(t *testing.T) {
	h, err := HashPassword("s3cret")
	if err != nil {
		t.Fatal(err)
	}
	if !CheckPassword(h, "s3cret") || CheckPassword(h, "wrong") {
		t.Fatal("password check mismatch")
	}
}

func TestMiddleware(t *testing.T) {
	ts := NewTokenService(testSecret, time.Minute)
	cashier, _, _ := ts.IssueAccess(uuid.New(), RoleCashier)
	manager, _, _ := ts.IssueAccess(uuid.New(), RoleManager)

	ok := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	h := Authenticate(ts)(RequireRole(RoleManager, RoleOwner)(ok))

	cases := []struct {
		name   string
		header string
		want   int
	}{
		{"no token", "", http.StatusUnauthorized},
		{"garbage", "Bearer nope", http.StatusUnauthorized},
		{"wrong role", "Bearer " + cashier, http.StatusForbidden},
		{"allowed", "Bearer " + manager, http.StatusNoContent},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodGet, "/", nil)
			if c.header != "" {
				req.Header.Set("Authorization", c.header)
			}
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)
			if rec.Code != c.want {
				t.Fatalf("status = %d, want %d", rec.Code, c.want)
			}
		})
	}
}
