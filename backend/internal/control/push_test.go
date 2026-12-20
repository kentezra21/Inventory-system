package control

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// A fake Google: signs in with the service account and accepts sends,
// except to the token "dead", which is no longer registered.
func TestFCMSignsInOnceAndReportsDeadTokens(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var signIns atomic.Int32
	oauth := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		claims := jwt.MapClaims{}
		_, err := jwt.ParseWithClaims(r.Form.Get("assertion"), claims, func(*jwt.Token) (any, error) { return &key.PublicKey, nil })
		if err != nil || claims["iss"] != "nk@test.iam.gserviceaccount.com" ||
			!strings.Contains(claims["scope"].(string), "firebase.messaging") {
			http.Error(w, `{"error_description":"bad assertion"}`, http.StatusBadRequest)
			return
		}
		signIns.Add(1)
		_ = json.NewEncoder(w).Encode(map[string]any{"access_token": "access-1", "expires_in": 3600})
	}))
	defer oauth.Close()

	var mu sync.Mutex
	var got []map[string]any
	fcm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer access-1" {
			http.Error(w, "unauthenticated", http.StatusUnauthorized)
			return
		}
		var body struct {
			Message map[string]any `json:"message"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Message["token"] == "dead" {
			http.Error(w, `{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}`, http.StatusNotFound)
			return
		}
		mu.Lock()
		got = append(got, body.Message)
		mu.Unlock()
		_, _ = w.Write([]byte(`{"name":"projects/nk-test/messages/1"}`))
	}))
	defer fcm.Close()

	pemKey := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: must(x509.MarshalPKCS8PrivateKey(key))})
	sa, _ := json.Marshal(map[string]string{
		"type": "service_account", "project_id": "nk-test", "private_key": string(pemKey),
		"client_email": "nk@test.iam.gserviceaccount.com", "token_uri": oauth.URL,
	})
	f, err := NewFCM(sa)
	if err != nil {
		t.Fatal(err)
	}
	f.sendURL = fcm.URL

	m := PushMessage{Tokens: []string{"phone-a", "dead", "phone-b"}, Title: "Milk is running low",
		Body: "Duka: 3 left.", Tag: "stock-1", Data: map[string]string{"type": "stock.low"}}
	res, err := f.Push(context.Background(), m)
	if err != nil {
		t.Fatal(err)
	}
	if res.Sent != 2 || len(res.Invalid) != 1 || res.Invalid[0] != "dead" || !res.Configured {
		t.Fatalf("result %+v", res)
	}
	if _, err := f.Push(context.Background(), PushMessage{Tokens: []string{"phone-a"}, Title: "Again"}); err != nil {
		t.Fatal(err)
	}
	if n := signIns.Load(); n != 1 {
		t.Fatalf("signed in %d times, want 1 (the access token is reused)", n)
	}
	android := got[0]["android"].(map[string]any)
	if android["priority"] != "high" || android["notification"].(map[string]any)["tag"] != "stock-1" {
		t.Fatalf("android options %v", android)
	}
	if got[0]["notification"].(map[string]any)["title"] != "Milk is running low" {
		t.Fatalf("notification %v", got[0]["notification"])
	}
	if ch := android["notification"].(map[string]any)["channel_id"]; ch != "stock_alerts" {
		t.Fatalf("an alert without a kind (an older shop) went to channel %v", ch)
	}
	if _, err := f.Push(context.Background(), PushMessage{Tokens: []string{"phone-a"}, Title: "Sale 450.00", Kind: "sales"}); err != nil {
		t.Fatal(err)
	}
	if ch := got[len(got)-1]["android"].(map[string]any)["notification"].(map[string]any)["channel_id"]; ch != "sales_alerts" {
		t.Fatalf("a sales alert went to channel %v", ch)
	}

	if _, err := NewFCM([]byte(`{"type":"authorized_user"}`)); err == nil {
		t.Fatal("a non-service-account key was accepted")
	}
}

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

type fakePusher struct{ got []PushMessage }

func (p *fakePusher) Push(_ context.Context, m PushMessage) (PushResult, error) {
	p.got = append(p.got, m)
	return PushResult{Configured: true, Sent: len(m.Tokens), Invalid: []string{}}, nil
}

func TestPushEndpointChecksTheShopAndItsPlan(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	token, hash, err := NewInstallationToken()
	if err != nil {
		t.Fatal(err)
	}
	id, err := s.CreateInstallation(ctx, "Push shop "+uuid.NewString()[:6], "", hash)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM installations WHERE id = $1`, id) })
	key, err := s.SigningKey(ctx)
	if err != nil {
		t.Fatal(err)
	}

	serve := func(opts ...Option) *httptest.Server {
		srv := httptest.NewServer(NewServer(pool, s, NewTokens(strings.Repeat("k", 32), time.Hour), &recorder{},
			LicenseConfig{Key: key}, []string{"*"}, opts...))
		t.Cleanup(srv.Close)
		return srv
	}
	post := func(srv *httptest.Server, bearer string, kind ...string) (int, PushResult) {
		t.Helper()
		m := PushMessage{Tokens: []string{"phone-a"}, Title: "Sugar is out of stock", Body: "None left."}
		if len(kind) > 0 {
			m.Kind = kind[0]
		}
		body, _ := json.Marshal(m)
		req, _ := http.NewRequest(http.MethodPost, srv.URL+"/control/v1/ingest/push", bytes.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+bearer)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var out PushResult
		_ = json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	setPlan := func(p license.Plan) {
		if err := s.SetSubscription(ctx, id, Subscription{Plan: p, Overrides: map[license.Feature]bool{}, GraceDays: 7}); err != nil {
			t.Fatal(err)
		}
	}

	pusher := &fakePusher{}
	on := serve(WithPusher(pusher))
	if code, _ := post(on, "dkf_not-a-shop"); code != http.StatusUnauthorized {
		t.Fatalf("unknown token: %d", code)
	}
	setPlan(license.PlanBasic)
	if code, _ := post(on, token); code != http.StatusForbidden {
		t.Fatalf("basic plan: %d, want 403", code)
	}
	if code, _ := post(on, token, "sales"); code != http.StatusForbidden {
		t.Fatalf("sales alert on basic: %d, want 403", code)
	}
	setPlan(license.PlanPro)
	if code, res := post(on, token); code != http.StatusOK || res.Sent != 1 || len(pusher.got) != 1 {
		t.Fatalf("pro: %d %+v", code, res)
	}
	if code, _ := post(on, token, "sales"); code != http.StatusOK || pusher.got[1].Kind != "sales" {
		t.Fatalf("sales alert on pro: %d", code)
	}
	if code, _ := post(on, token, "weather"); code != http.StatusBadRequest {
		t.Fatalf("unknown kind: %d, want 400", code)
	}
	// The developer can switch sales alerts off for one Pro shop.
	if err := s.SetSubscription(ctx, id, Subscription{Plan: license.PlanPro,
		Overrides: map[license.Feature]bool{license.FeatureSalesPush: false}, GraceDays: 7}); err != nil {
		t.Fatal(err)
	}
	if code, _ := post(on, token, "sales"); code != http.StatusForbidden {
		t.Fatalf("sales alerts switched off: %d, want 403", code)
	}
	if code, _ := post(on, token); code != http.StatusOK {
		t.Fatalf("low stock with sales switched off: %d", code)
	}
	// Without Firebase set up, shops are told so and nothing is sent.
	if code, res := post(serve(), token); code != http.StatusOK || res.Configured {
		t.Fatalf("not configured: %d %+v", code, res)
	}
}
