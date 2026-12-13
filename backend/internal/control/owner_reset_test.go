package control

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestOwnerResetCodes(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	shop := func(name string) (uuid.UUID, string) {
		token, hash, err := NewInstallationToken()
		if err != nil {
			t.Fatal(err)
		}
		id, err := s.CreateInstallation(ctx, name+" "+uuid.NewString()[:6], "", hash)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM installations WHERE id = $1`, id) })
		return id, token
	}
	a, tokenA := shop("Reset shop A")
	_, tokenB := shop("Reset shop B")
	key, err := s.SigningKey(ctx)
	if err != nil {
		t.Fatal(err)
	}
	tokens := NewTokens(strings.Repeat("k", 32), time.Hour)
	alerts := &recorder{}
	srv := httptest.NewServer(NewServer(pool, s, tokens, alerts, LicenseConfig{Key: key}, []string{"*"}))
	t.Cleanup(srv.Close)

	post := func(path, bearer string, body any) (int, map[string]any) {
		t.Helper()
		raw, _ := json.Marshal(body)
		req, _ := http.NewRequest(http.MethodPost, srv.URL+path, bytes.NewReader(raw))
		req.Header.Set("Authorization", "Bearer "+bearer)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		out := map[string]any{}
		_ = json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	redeem := func(token, code string) int {
		code2, _ := post("/control/v1/ingest/owner-reset", token, map[string]string{"code": code})
		return code2
	}

	dev, _, err := tokens.Issue(uuid.New())
	if err != nil {
		t.Fatal(err)
	}
	if code, _ := post("/control/v1/installations/"+a.String()+"/owner-reset", "not-a-developer", nil); code != http.StatusUnauthorized {
		t.Fatalf("issuing without signing in: %d", code)
	}
	status, out := post("/control/v1/installations/"+a.String()+"/owner-reset", dev, nil)
	resetCode, _ := out["reset_code"].(string)
	if status != http.StatusOK || len(NormalizeCode(resetCode)) != codeLength {
		t.Fatalf("issue: %d %v", status, out)
	}

	if got := redeem("dkf_not-a-shop", resetCode); got != http.StatusUnauthorized {
		t.Fatalf("unknown server: %d", got)
	}
	if got := redeem(tokenB, resetCode); got != http.StatusBadRequest {
		t.Fatalf("another shop's code: %d", got)
	}
	if got := redeem(tokenA, "AAAA-AAAA-AAAA"); got != http.StatusBadRequest {
		t.Fatalf("wrong code: %d", got)
	}
	if got := redeem(tokenA, strings.ToLower(resetCode)); got != http.StatusNoContent {
		t.Fatalf("right code: %d", got)
	}
	if got := redeem(tokenA, resetCode); got != http.StatusBadRequest {
		t.Fatalf("used twice: %d", got)
	}
	deadline := time.Now().Add(2 * time.Second)
	for !strings.Contains(strings.Join(alerts.titles(), "|"), "owner password reset") && time.Now().Before(deadline) {
		time.Sleep(20 * time.Millisecond)
	}
	if !strings.Contains(strings.Join(alerts.titles(), "|"), "owner password reset") {
		t.Fatalf("no alert for the reset: %v", alerts.titles())
	}

	old, hash, hint, _ := NewSignupCode()
	if _, err := s.NewOwnerReset(ctx, a, hash, hint, time.Now().Add(-25*time.Hour)); err != nil {
		t.Fatal(err)
	}
	if got := redeem(tokenA, old); got != http.StatusGone {
		t.Fatalf("expired code: %d", got)
	}
	if _, err := s.NewOwnerReset(ctx, uuid.New(), hash, hint, time.Now()); err != ErrNotFound {
		t.Fatalf("code for no shop: %v", err)
	}
}
