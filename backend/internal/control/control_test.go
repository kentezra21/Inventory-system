package control

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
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

	"github.com/kentezra21/inventory-system/backend/controlmigrations"
	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/db"
	"github.com/kentezra21/inventory-system/backend/internal/license"
	"github.com/kentezra21/inventory-system/backend/internal/telemetry"
)

// Integration tests use a database next to TEST_DATABASE_URL's, named
// inventory_control_test, which they create on first use.
func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	raw := os.Getenv("TEST_DATABASE_URL")
	if raw == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	u, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	u.Path = "/inventory_control_test"
	ctx := context.Background()
	if err := db.EnsureDatabase(ctx, u.String()); err != nil {
		t.Fatal(err)
	}
	if err := db.MigrateFS(u.String(), controlmigrations.FS); err != nil {
		t.Fatal(err)
	}
	pool, err := db.Connect(ctx, u.String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

// recorder is a Notifier that keeps what it was asked to send.
type recorder struct {
	mu   sync.Mutex
	sent []Alert
}

func (r *recorder) Send(_ context.Context, a Alert) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.sent = append(r.sent, a)
	return nil
}

func (r *recorder) Describe() string { return "test" }

func (r *recorder) titles() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	var out []string
	for _, a := range r.sent {
		out = append(out, a.Title)
	}
	return out
}

func TestOutageLifecycleAndUptime(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	token, hash, err := NewInstallationToken()
	if err != nil {
		t.Fatal(err)
	}
	name := "Shop " + uuid.NewString()[:6]
	id, err := s.CreateInstallation(ctx, name, "0700 000 000", hash)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.DeleteInstallation(context.Background(), id) })

	// Times relative to a fixed "now" an hour ago, so the outage is in range.
	t0 := time.Now().Add(-time.Hour).Truncate(time.Second)
	hb := telemetry.Heartbeat{Version: "1.2.0", DBOK: true, StartedAt: t0,
		Usage: telemetry.Usage{ActivePOS: 3, ActiveInventory: 1, TodayPOS: 4, TodayInventory: 2, SalesToday: 17},
		Events: []telemetry.Event{{ID: 1, App: "pos", Kind: "network_error", Message: "Connection timed out", Count: 4,
			Platform: "android", AppVersion: "1.0.0", FirstAt: t0, LastAt: t0}}}

	_, tr, _, err := s.RecordHeartbeat(ctx, HashToken(token), hb, t0)
	if err != nil {
		t.Fatal(err)
	}
	if tr == nil || tr.From != StatusPending || tr.To != StatusUp {
		t.Fatalf("first heartbeat should bring it up: %+v", tr)
	}
	if _, _, _, err := s.RecordHeartbeat(ctx, "nope", hb, t0); err != ErrUnknownToken {
		t.Fatalf("unknown token: %v", err)
	}

	// Silent for 10 minutes: the monitor marks it down from its last heartbeat.
	down, err := s.MarkSilent(ctx, t0.Add(10*time.Minute).Add(-3*time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	var ours *Transition
	for i := range down {
		if down[i].ID == id {
			ours = &down[i]
		}
	}
	if ours == nil || ours.Reason != "no_heartbeat" || !ours.Since.Equal(t0) {
		t.Fatalf("expected a no_heartbeat outage from t0: %+v", down)
	}

	// Back 30 minutes after it went quiet. The same event resent is ignored.
	back := t0.Add(30 * time.Minute)
	_, tr, _, err = s.RecordHeartbeat(ctx, HashToken(token), hb, back)
	if err != nil {
		t.Fatal(err)
	}
	if tr == nil || tr.To != StatusUp || tr.From != StatusDown || tr.Down != 30*time.Minute {
		t.Fatalf("recovery: %+v", tr)
	}

	// A database failure is an outage too, ended by the next healthy heartbeat.
	hb.DBOK, hb.Events = false, nil
	if _, tr, _, err = s.RecordHeartbeat(ctx, HashToken(token), hb, back.Add(time.Minute)); err != nil || tr.Reason != "database_down" {
		t.Fatalf("database down: %+v %v", tr, err)
	}
	hb.DBOK = true
	if _, tr, _, err = s.RecordHeartbeat(ctx, HashToken(token), hb, back.Add(3*time.Minute)); err != nil || tr.To != StatusUp {
		t.Fatalf("database back: %+v %v", tr, err)
	}

	now := t0.Add(60 * time.Minute)
	up, err := s.Uptime(ctx, id, now)
	if err != nil {
		t.Fatal(err)
	}
	// 32 of 60 minutes down since the first heartbeat.
	if up.H24 == nil || *up.H24 < 0.465 || *up.H24 > 0.468 || up.Down30dSec != 32*60 {
		t.Fatalf("uptime: %+v (24h %v)", up, deref(up.H24))
	}

	incidents, err := s.Incidents(ctx, &id, 10, now)
	if err != nil || len(incidents) != 2 || incidents[0].Reason != "database_down" || incidents[1].EndedAt == nil {
		t.Fatalf("incidents: %+v %v", incidents, err)
	}

	errs, err := s.ErrorGroups(ctx, ErrorFilter{InstallationID: &id, Days: 7, Limit: 10}, now)
	if err != nil || len(errs) != 1 || errs[0].Count != 4 || errs[0].InstallationName != name {
		t.Fatalf("errors (resent event must not double): %+v %v", errs, err)
	}

	inst, err := s.Installation(ctx, id, now)
	if err != nil || inst.Status != StatusUp || inst.Usage.ActivePOS != 3 || inst.Version != "1.2.0" || inst.OpenIncident != nil {
		t.Fatalf("installation: %+v %v", inst, err)
	}
	days, err := s.DailyUsage(ctx, &id, 3, 0, now)
	if err != nil || len(days) != 3 {
		t.Fatalf("daily: %+v %v", days, err)
	}
	// Each day with heartbeats reports that day's last count, not a sum of
	// every heartbeat. (The test's hour may straddle midnight.)
	var seen int
	for _, d := range days {
		if d.PeakPOS > 0 {
			seen++
			if d.Sales != 17 || d.UsersPOS != 4 || d.Uptime == nil {
				t.Fatalf("daily row: %+v", d)
			}
		}
	}
	if seen == 0 {
		t.Fatalf("no day has usage: %+v", days)
	}
}

func deref(f *float64) any {
	if f == nil {
		return nil
	}
	return *f
}

func TestConsoleAPI(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	email := "dev-" + uuid.NewString()[:8] + "@test.local"
	hash, _ := auth.HashPassword("correct horse battery")
	if err := s.CreateDeveloper(ctx, email, "Dev", hash); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM developers WHERE email = $1`, email) })

	alerts := &recorder{}
	key, err := s.SigningKey(ctx)
	if err != nil {
		t.Fatal(err)
	}
	lic := LicenseConfig{Key: key, Support: "Call 0700 000 000"}
	srv := httptest.NewServer(NewServer(pool, s, NewTokens(strings.Repeat("k", 32), time.Hour), alerts, lic, []string{"*"}))
	t.Cleanup(srv.Close) // registered first, so it runs after the deletes below

	call := func(method, path, token string, body any) (int, map[string]any) {
		t.Helper()
		var rd io.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			rd = bytes.NewReader(b)
		}
		req, _ := http.NewRequest(method, srv.URL+path, rd)
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		out := map[string]any{}
		_ = json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}

	if code, _ := call("GET", "/control/v1/overview", "", nil); code != 401 {
		t.Fatalf("overview without a session: %d", code)
	}
	if code, _ := call("POST", "/control/v1/auth/login", "", map[string]string{"email": email, "password": "wrong"}); code != 401 {
		t.Fatalf("wrong password: %d", code)
	}
	code, login := call("POST", "/control/v1/auth/login", "", map[string]string{"email": email, "password": "correct horse battery"})
	if code != 200 {
		t.Fatalf("login: %d %v", code, login)
	}
	dev := login["access_token"].(string)

	code, created := call("POST", "/control/v1/installations", dev, map[string]string{"name": "Mama Mboga Shop", "contact": "Jane"})
	signup, _ := created["signup_code"].(string)
	if code != 201 || len(signup) != 14 || created["installation"].(map[string]any)["activated_at"] != nil {
		t.Fatalf("create: %d %v", code, created)
	}
	instID := created["installation"].(map[string]any)["id"].(string)
	t.Cleanup(func() { call("DELETE", "/control/v1/installations/"+instID, dev, nil) })

	// One owner, two shops: the second joins the first's business by name.
	biz := "Wanjiku Stores " + uuid.NewString()[:6]
	if code, upd := call("PATCH", "/control/v1/installations/"+instID, dev,
		map[string]string{"name": "Mama Mboga Shop", "contact": "Jane", "business": biz}); code != 200 || upd["business"] == nil {
		t.Fatalf("put shop in a business: %d %v", code, upd)
	}
	code, second := call("POST", "/control/v1/installations", dev,
		map[string]string{"name": "Mama Mboga Kilimani", "business": " " + strings.ToUpper(biz) + " "})
	if code != 201 {
		t.Fatalf("second shop: %d %v", code, second)
	}
	secondID := second["installation"].(map[string]any)["id"].(string)
	t.Cleanup(func() { call("DELETE", "/control/v1/installations/"+secondID, dev, nil) })
	b1 := second["installation"].(map[string]any)["business"].(map[string]any)
	if b1["name"] != biz {
		t.Fatalf("second shop's business: %v", b1)
	}
	if code, ren := call("PATCH", "/control/v1/businesses/"+b1["id"].(string), dev, map[string]string{"name": biz + " Ltd"}); code != 200 || ren["name"] != biz+" Ltd" {
		t.Fatalf("rename business: %d %v", code, ren)
	}
	_, got := call("GET", "/control/v1/installations/"+instID, dev, nil)
	if b := got["installation"].(map[string]any)["business"].(map[string]any); b["name"] != biz+" Ltd" || b["id"] != b1["id"] {
		t.Fatalf("first shop after rename: %v", b)
	}
	// Leaving the business: the last shop out removes it.
	for _, id := range []string{instID, secondID} {
		name := map[string]string{instID: "Mama Mboga Shop", secondID: "Mama Mboga Kilimani"}[id]
		if code, upd := call("PATCH", "/control/v1/installations/"+id, dev, map[string]string{"name": name, "contact": "Jane"}); code != 200 || upd["business"] != nil {
			t.Fatalf("leave business: %d %v", code, upd)
		}
	}
	var left int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM businesses WHERE id = $1`, b1["id"]).Scan(&left)
	if left != 0 {
		t.Fatal("empty business was kept")
	}

	// The shop's server activates with the code, typed loosely; the code then
	// stops working.
	if code, bad := call("POST", "/control/v1/activate", "", map[string]string{"code": "AAAA-AAAA-AAAA"}); code != 400 || bad["error"].(map[string]any)["code"] != "invalid_code" {
		t.Fatalf("wrong code: %d %v", code, bad)
	}
	code, act := call("POST", "/control/v1/activate", "", map[string]string{"code": strings.ToLower(strings.ReplaceAll(signup, "-", " ")), "version": "1.0.0"})
	if code != 200 || !strings.HasPrefix(act["token"].(string), "dkf_") || act["installation_id"] != instID || act["public_key"] == "" || act["entitlement"] == nil {
		t.Fatalf("activate: %d %v", code, act)
	}
	waitFor(t, func() bool { return contains(alerts.titles(), "Mama Mboga Shop is set up") })
	instToken := act["token"].(string)
	if code, used := call("POST", "/control/v1/activate", "", map[string]string{"code": signup}); code != 409 || used["error"].(map[string]any)["code"] != "code_used" {
		t.Fatalf("code reused: %d %v", code, used)
	}

	// A developer session can't post heartbeats, and an installation token
	// can't open the console.
	if code, _ := call("POST", "/control/v1/ingest/heartbeat", dev, telemetry.Heartbeat{DBOK: true}); code != 401 {
		t.Fatalf("heartbeat with a developer token: %d", code)
	}
	if code, _ := call("GET", "/control/v1/installations", instToken, nil); code != 401 {
		t.Fatalf("console with an installation token: %d", code)
	}
	if code, _ := call("POST", "/control/v1/ingest/heartbeat", instToken, telemetry.Heartbeat{DBOK: true, Version: "1.0.0"}); code != 200 {
		t.Fatalf("heartbeat: %d", code)
	}
	waitFor(t, func() bool { return contains(alerts.titles(), "Mama Mboga Shop connected") })

	code, detail := call("GET", "/control/v1/installations/"+instID, dev, nil)
	if code != 200 || detail["installation"].(map[string]any)["status"] != "up" || len(detail["daily"].([]any)) != 30 {
		t.Fatalf("detail: %d %v", code, detail)
	}
	if code, ov := call("GET", "/control/v1/overview", dev, nil); code != 200 || ov["installations"].(map[string]any)["up"].(float64) < 1 {
		t.Fatalf("overview: %d %v", code, ov)
	}

	// Plans: switch the shop to Pro with charts off and a due date, record a
	// payment, and check what the shop receives in its heartbeat reply.
	code, plans := call("GET", "/control/v1/plans", dev, nil)
	if code != 200 || len(plans["catalog"].([]any)) != len(license.Catalog) {
		t.Fatalf("plans: %d %v", code, plans)
	}
	pub, err := license.ParsePublicKey(plans["public_key"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if code, bad := call("PUT", "/control/v1/installations/"+instID+"/subscription", dev,
		map[string]any{"plan": "gold", "grace_days": 7}); code != 400 {
		t.Fatalf("unknown plan accepted: %d %v", code, bad)
	}
	code, inst := call("PUT", "/control/v1/installations/"+instID+"/subscription", dev, map[string]any{
		"plan": "pro", "overrides": map[string]bool{"charts": false}, "paid_until": "2020-01-31", "grace_days": 7,
	})
	if code != 200 || inst["license"].(map[string]any)["billing"] != "locked" {
		t.Fatalf("subscription: %d %v", code, inst)
	}
	code, paid := call("POST", "/control/v1/installations/"+instID+"/payments", dev, map[string]any{"months": 1, "note": "M-Pesa QX12"})
	if code != 200 || paid["installation"].(map[string]any)["license"].(map[string]any)["billing"] != "active" {
		t.Fatalf("payment should reactivate (paying late restarts from today): %d %v", code, paid)
	}

	body, _ := json.Marshal(telemetry.Heartbeat{DBOK: true, Devices: 3, License: "active"})
	req, _ := http.NewRequest("POST", srv.URL+"/control/v1/ingest/heartbeat", bytes.NewReader(body))
	req.Header.Set("Authorization", "Bearer "+instToken)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var reply struct{ Entitlement license.Signed }
	_ = json.NewDecoder(res.Body).Decode(&reply)
	res.Body.Close()
	ent, err := reply.Entitlement.Verify(pub)
	if err != nil {
		t.Fatalf("entitlement doesn't verify with the published key: %v", err)
	}
	if ent.Plan != license.PlanPro || ent.Has(license.FeatureCharts) || !ent.Has(license.FeatureReceiptArchive) ||
		ent.MaxCaptureDevices != 4 || ent.PaidUntil == "" || ent.Support != "Call 0700 000 000" || ent.InstallationID != instID {
		t.Fatalf("entitlement: %+v", ent)
	}
	code, detail = call("GET", "/control/v1/installations/"+instID, dev, nil)
	if code != 200 || detail["installation"].(map[string]any)["devices_in_use"].(float64) != 3 || len(detail["payments"].([]any)) != 1 {
		t.Fatalf("detail after heartbeat: %d %v", code, detail)
	}

	// After rotating, the old token stops working.
	code, rotated := call("POST", "/control/v1/installations/"+instID+"/token", dev, nil)
	if code != 200 || rotated["token"] == instToken {
		t.Fatalf("rotate: %d", code)
	}
	if code, _ := call("POST", "/control/v1/ingest/heartbeat", instToken, telemetry.Heartbeat{DBOK: true}); code != 401 {
		t.Fatalf("old token after rotate: %d", code)
	}
	newToken := rotated["token"].(string)

	// Two servers on one licence: heartbeats keep coming from a process
	// older than the newest; after a few, the developer is warned.
	older, newer := time.Now().Add(-time.Hour), time.Now()
	call("POST", "/control/v1/ingest/heartbeat", newToken, telemetry.Heartbeat{DBOK: true, StartedAt: newer})
	for range 3 {
		call("POST", "/control/v1/ingest/heartbeat", newToken, telemetry.Heartbeat{DBOK: true, StartedAt: older})
		call("POST", "/control/v1/ingest/heartbeat", newToken, telemetry.Heartbeat{DBOK: true, StartedAt: newer})
	}
	waitFor(t, func() bool { return contains(alerts.titles(), "Mama Mboga Shop may be running on two servers") })
	code, detail = call("GET", "/control/v1/installations/"+instID, dev, nil)
	if code != 200 || detail["installation"].(map[string]any)["clone_suspected_at"] == nil {
		t.Fatalf("copy warning: %d %v", code, detail["installation"])
	}
	if code, _ := call("POST", "/control/v1/installations/"+instID+"/dismiss-copy-warning", dev, nil); code != 204 {
		t.Fatalf("dismiss: %d", code)
	}

	// Moving the shop: a new code, used by the new server, disconnects the old one.
	code, fresh := call("POST", "/control/v1/installations/"+instID+"/signup-code", dev, nil)
	if code != 200 || fresh["signup_code"] == signup {
		t.Fatalf("new code: %d %v", code, fresh)
	}
	code, detail = call("GET", "/control/v1/installations/"+instID, dev, nil)
	if sc := detail["installation"].(map[string]any)["signup_code"].(map[string]any); sc["used_at"] != nil || sc["hint"] != fresh["hint"] {
		t.Fatalf("latest code in detail: %v", sc)
	}
	if code, act = call("POST", "/control/v1/activate", "", map[string]string{"code": fresh["signup_code"].(string)}); code != 200 {
		t.Fatalf("re-activate: %d %v", code, act)
	}
	if code, gone := call("POST", "/control/v1/ingest/heartbeat", newToken, telemetry.Heartbeat{DBOK: true}); code != 401 || gone["error"].(map[string]any)["code"] != "unknown_installation" {
		t.Fatalf("old server after moving: %d %v", code, gone)
	}
	if code, _ := call("POST", "/control/v1/ingest/heartbeat", act["token"].(string), telemetry.Heartbeat{DBOK: true}); code != 200 {
		t.Fatalf("new server: %d", code)
	}

	if code, _ := call("POST", "/control/v1/alerts/test", dev, nil); code != 200 {
		t.Fatalf("test alert: %d", code)
	}
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	for range 100 {
		if ok() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("condition not met in time")
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

func TestAlertText(t *testing.T) {
	cases := []struct {
		t     Transition
		title string
		body  string
	}{
		{Transition{Name: "Duka A", From: StatusUp, To: StatusDown, Reason: "no_heartbeat",
			Since: time.Date(2026, 1, 1, 9, 5, 0, 0, time.UTC)}, "Duka A is down", "No heartbeat since 09:05 UTC"},
		{Transition{Name: "Duka A", From: StatusUp, To: StatusDown, Reason: "database_down"}, "Duka A is down", "can't reach its database"},
		{Transition{Name: "Duka A", From: StatusDown, To: StatusUp, Down: 95 * time.Minute}, "Duka A is back up", "Down for 1 h 35 min."},
		{Transition{Name: "Duka A", From: StatusPending, To: StatusUp}, "Duka A connected", "First heartbeat"},
	}
	for _, c := range cases {
		a, ok := alertFor(c.t)
		if !ok || a.Title != c.title || !strings.Contains(a.Body, c.body) {
			t.Errorf("%+v: got %+v", c.t, a)
		}
	}
	if humanDuration(2*time.Minute) != "2 minutes" || humanDuration(time.Hour) != "1 hour" || humanDuration(72*time.Hour) != "3 days" {
		t.Error("humanDuration")
	}
}

func TestNtfySendsHeaders(t *testing.T) {
	var got *http.Request
	var body string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r
		b, _ := io.ReadAll(r.Body)
		body = string(b)
	}))
	defer srv.Close()
	n := NewNtfy(srv.URL+"/nkflow-secret-topic", "tk")
	if err := n.Send(context.Background(), Alert{Title: "Down", Body: "hello", Priority: 5, Tags: "rotating_light"}); err != nil {
		t.Fatal(err)
	}
	if got.Header.Get("Title") != "Down" || got.Header.Get("Priority") != "5" || got.Header.Get("Authorization") != "Bearer tk" || body != "hello" {
		t.Fatalf("request: %v %q", got.Header, body)
	}
	if d := n.Describe(); strings.Contains(d, "secret") || !strings.Contains(d, "nkfl") {
		t.Fatalf("describe should mask the topic: %q", d)
	}
}

func TestLoginLimiter(t *testing.T) {
	l := newLoginLimiter()
	now := time.Now()
	for range l.limit {
		if err := l.check("1.2.3.4", now); err != nil {
			t.Fatal("blocked too early")
		}
		l.fail("1.2.3.4", now)
	}
	if l.check("1.2.3.4", now) == nil {
		t.Fatal("should block after the limit")
	}
	if l.check("5.6.7.8", now) != nil {
		t.Fatal("other addresses are unaffected")
	}
	if l.check("1.2.3.4", now.Add(16*time.Minute)) != nil {
		t.Fatal("should unblock after the window")
	}
}
