package auth

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// call runs one handler as the signed-in person p, with chi's {id} set when
// id isn't empty.
func call(fn httpx.HandlerFunc, p Principal, id, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, "/", strings.NewReader(body))
	ctx := WithPrincipal(req.Context(), p)
	if id != "" {
		rc := chi.NewRouteContext()
		rc.URLParams.Add("id", id)
		ctx = context.WithValue(ctx, chi.RouteCtxKey, rc)
	}
	rec := httptest.NewRecorder()
	fn.ServeHTTP(rec, req.WithContext(ctx))
	return rec
}

func errorCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var out struct {
		Error struct{ Code string } `json:"error"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return out.Error.Code
}

func TestCheckNewPassword(t *testing.T) {
	for pw, ok := range map[string]bool{
		"short":                   false,
		"eight ch":                true,
		strings.Repeat("x", 72):   true,
		strings.Repeat("x", 73):   false,
		"Pa$$word with spaces 9!": true,
	} {
		if err := checkNewPassword(pw); (err == nil) != ok {
			t.Errorf("checkNewPassword(%q) = %v", pw, err)
		}
	}
}

// These are refused before the database is touched (the store is nil).
func TestPasswordRefusalsBeforeTheDatabase(t *testing.T) {
	h := NewHandler(nil, nil, time.Hour)
	me := Principal{UserID: uuid.New(), Role: RoleManager}

	rec := call(h.ChangePassword, me, "", `{"current_password":"password1","new_password":"short"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("short new password: %d %s", rec.Code, rec.Body)
	}
	for range 8 {
		h.passwords.fail(me.UserID.String(), time.Now())
	}
	rec = call(h.ChangePassword, me, "", `{"current_password":"guess","new_password":"password2"}`)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("after 8 wrong current passwords: %d %s", rec.Code, rec.Body)
	}

	rec = call(h.ResetStaffPassword, me, me.UserID.String(), `{"new_password":"password2"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("resetting your own password: %d %s", rec.Code, rec.Body)
	}
	rec = call(h.ResetStaffPassword, me, uuid.NewString(), `{"new_password":"short"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("short reset password: %d %s", rec.Code, rec.Body)
	}
}

func TestChangePassword(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	h := NewHandler(s, NewTokenService(testSecret, 15*time.Minute), time.Hour)
	u, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Wanjiru", "password1", RoleCashier)
	if err != nil {
		t.Fatal(err)
	}
	me := Principal{UserID: u.ID, Role: u.Role}
	// Another device the person is signed in on.
	_, other, _ := NewRefreshToken()
	if err := s.SaveRefreshToken(ctx, u.ID, other, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}

	rec := call(h.ChangePassword, me, "", `{"current_password":"wrong-one","new_password":"password2"}`)
	if rec.Code != http.StatusBadRequest || errorCode(t, rec) != "wrong_password" {
		t.Fatalf("wrong current password: %d %s", rec.Code, rec.Body)
	}
	rec = call(h.ChangePassword, me, "", `{"current_password":"password1","new_password":"password1"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("same password again: %d %s", rec.Code, rec.Body)
	}

	rec = call(h.ChangePassword, me, "", `{"current_password":"password1","new_password":"new Pa$$word"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("change: %d %s", rec.Code, rec.Body)
	}
	var session tokenResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &session); err != nil || session.AccessToken == "" || session.RefreshToken == "" {
		t.Fatalf("no new session in %s", rec.Body)
	}
	if _, err := s.ConsumeRefreshToken(ctx, other); !errors.Is(err, ErrNotFound) {
		t.Fatalf("the other device is still signed in: %v", err)
	}
	if _, err := s.ConsumeRefreshToken(ctx, HashRefreshToken(session.RefreshToken)); err != nil {
		t.Fatalf("this device's new session doesn't work: %v", err)
	}
	after, _ := s.UserByID(ctx, u.ID)
	if CheckPassword(after.PasswordHash, "password1") || !CheckPassword(after.PasswordHash, "new Pa$$word") {
		t.Fatal("the password didn't change")
	}
}

func TestResetPassword(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	mk := func(role Role) User {
		u, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Person", "password1", role)
		if err != nil {
			t.Fatal(err)
		}
		return u
	}
	cashier, manager, owner := mk(RoleCashier), mk(RoleManager), mk(RoleOwner)
	off := false
	if _, err := s.UpdateEmployee(ctx, RoleManager, cashier.ID, nil, &off, nil, 0); err != nil {
		t.Fatal(err)
	}
	// Disabling signed them out; a session made since shows the reset does too.
	_, token, _ := NewRefreshToken()
	if err := s.SaveRefreshToken(ctx, cashier.ID, token, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}

	if err := s.ResetPassword(ctx, RoleManager, cashier.ID, "password2"); err != nil {
		t.Fatalf("a manager resetting an employee: %v", err)
	}
	after, _ := s.UserByID(ctx, cashier.ID)
	if !CheckPassword(after.PasswordHash, "password2") {
		t.Fatal("the password didn't change")
	}
	if after.Active {
		t.Fatal("resetting the password enabled a disabled account")
	}
	if _, err := s.ConsumeRefreshToken(ctx, token); !errors.Is(err, ErrNotFound) {
		t.Fatalf("still signed in after a reset: %v", err)
	}

	for _, c := range []struct {
		by     Role
		target User
		want   error
	}{
		{RoleManager, manager, ErrNotAllowed},
		{RoleOwner, manager, nil},
		{RoleAdmin, owner, ErrNotAllowed},
		{RoleOwner, User{ID: uuid.New()}, ErrNotFound},
	} {
		if err := s.ResetPassword(ctx, c.by, c.target.ID, "password3"); !errors.Is(err, c.want) {
			t.Errorf("%s resetting %s: %v, want %v", c.by, c.target.Role, err, c.want)
		}
	}
}

func TestOwnerResetRefusalsBeforeTheDatabase(t *testing.T) {
	h := NewHandler(nil, nil, time.Hour)
	body := `{"email":"owner@shop.test","code":"K7QM-4XPT-9HDW","new_password":"new-password"}`
	if rec := call(h.OwnerReset, Principal{}, "", body); rec.Code != http.StatusConflict || errorCode(t, rec) != "not_connected" {
		t.Fatalf("a shop not connected to NK Flow: %d %s", rec.Code, rec.Body)
	}
	h.RedeemOwnerReset = func(context.Context, string) error { return nil }
	if rec := call(h.OwnerReset, Principal{}, "", `{"email":"o@s.t","code":"x","new_password":"short"}`); rec.Code != http.StatusBadRequest {
		t.Fatalf("short password: %d %s", rec.Code, rec.Body)
	}
	// These requests skip the client-IP middleware, so they count as "unknown".
	for range 8 {
		h.ownerResets.fail("unknown", time.Now())
	}
	if rec := call(h.OwnerReset, Principal{}, "", body); rec.Code != http.StatusTooManyRequests {
		t.Fatalf("after 8 failures: %d %s", rec.Code, rec.Body)
	}
}

func TestOwnerReset(t *testing.T) {
	s := newTestStore(t)
	ctx := context.Background()
	h := NewHandler(s, NewTokenService(testSecret, 15*time.Minute), time.Hour)
	var redeemed []string
	h.RedeemOwnerReset = func(_ context.Context, code string) error {
		if code != "GOOD-CODE" {
			return &httpx.Error{Status: http.StatusBadRequest, Code: "invalid_code", Message: "That reset code isn’t right."}
		}
		redeemed = append(redeemed, code)
		return nil
	}
	owner, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Owner", "password1", RoleOwner)
	if err != nil {
		t.Fatal(err)
	}
	cashier, err := s.CreateUser(ctx, uuid.NewString()+"@test.local", "Cashier", "password1", RoleCashier)
	if err != nil {
		t.Fatal(err)
	}
	_, other, _ := NewRefreshToken()
	if err := s.SaveRefreshToken(ctx, owner.ID, other, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	reset := func(email, code string) *httptest.ResponseRecorder {
		body, _ := json.Marshal(map[string]string{"email": email, "code": code, "new_password": "brand-new-1"})
		return call(h.OwnerReset, Principal{}, "", string(body))
	}

	if rec := reset(cashier.Email, "GOOD-CODE"); rec.Code != http.StatusBadRequest || errorCode(t, rec) != "not_owner" {
		t.Fatalf("a cashier's email: %d %s", rec.Code, rec.Body)
	}
	if len(redeemed) != 0 {
		t.Fatal("the code was used up for an email that isn't the owner's")
	}
	if rec := reset(owner.Email, "WRONG"); rec.Code != http.StatusBadRequest || errorCode(t, rec) != "invalid_code" {
		t.Fatalf("wrong code: %d %s", rec.Code, rec.Body)
	}
	rec := reset(strings.ToUpper(owner.Email), "GOOD-CODE")
	var session tokenResponse
	if rec.Code != http.StatusOK || json.Unmarshal(rec.Body.Bytes(), &session) != nil || session.User.ID != owner.ID {
		t.Fatalf("reset: %d %s", rec.Code, rec.Body)
	}
	after, _ := s.UserByID(ctx, owner.ID)
	if !CheckPassword(after.PasswordHash, "brand-new-1") {
		t.Fatal("the password didn't change")
	}
	if _, err := s.ConsumeRefreshToken(ctx, other); !errors.Is(err, ErrNotFound) {
		t.Fatalf("the owner's other devices are still signed in: %v", err)
	}
}
