package control

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"github.com/kentezra21/inventory-system/backend/internal/telemetry"
)

func TestSlug(t *testing.T) {
	for in, want := range map[string]string{
		"Mama's Duka (Town)": "mamas-duka-town",
		"  Hardware & Co.  ": "hardware-co",
		"Ñandú":              "and",
		"!!!":                "shop",
		"A very long shop name that keeps going on": "a-very-long-shop-name-that-kee",
	} {
		if got := slug(in); got != want {
			t.Errorf("slug(%q) = %q, want %q", in, got, want)
		}
	}
}

// fakeCloudflare keeps tunnels and DNS records in memory, and like the real
// one refuses to delete a tunnel while a connector is connected.
type fakeCloudflare struct {
	mu        sync.Mutex
	tunnels   map[string]string    // id → name
	routes    map[string]string    // id → "host service"
	dns       map[string]dnsRecord // name → record
	connected map[string]bool      // tunnel id → a PC is connected
	calls     []string
}

func newFakeCloudflare(t *testing.T) (*fakeCloudflare, *Cloudflare) {
	f := &fakeCloudflare{tunnels: map[string]string{}, routes: map[string]string{}, dns: map[string]dnsRecord{},
		connected: map[string]bool{}}
	srv := httptest.NewServer(http.HandlerFunc(f.serve))
	t.Cleanup(srv.Close)
	cf := NewCloudflare("cf-token", "acct", "zone", "nkflow.test")
	cf.base = srv.URL
	return f, cf
}

func (f *fakeCloudflare) serve(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, r.Method+" "+r.URL.Path)
	ok := func(result any) { _ = json.NewEncoder(w).Encode(map[string]any{"success": true, "result": result}) }
	fail := func(code int, msg string) {
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]any{"success": false, "errors": []map[string]any{{"code": code, "message": msg}}})
	}
	if r.Header.Get("Authorization") != "Bearer cf-token" {
		fail(10000, "Authentication error")
		return
	}
	var body map[string]any
	_ = json.NewDecoder(r.Body).Decode(&body)
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	switch {
	case r.Method == "POST" && r.URL.Path == "/accounts/acct/cfd_tunnel":
		if body["config_src"] != "cloudflare" {
			fail(1, "want config_src cloudflare")
			return
		}
		id := uuid.NewString()
		f.tunnels[id] = body["name"].(string)
		ok(map[string]any{"id": id})
	case r.Method == "GET" && len(parts) == 5 && parts[4] == "token":
		ok("token-" + parts[3])
	case r.Method == "PUT" && len(parts) == 5 && parts[4] == "configurations":
		ingress := body["config"].(map[string]any)["ingress"].([]any)
		first := ingress[0].(map[string]any)
		if last := ingress[len(ingress)-1].(map[string]any); last["hostname"] != nil {
			fail(1, "no catch-all rule")
			return
		}
		f.routes[parts[3]] = first["hostname"].(string) + " " + first["service"].(string)
		ok(map[string]any{})
	case r.Method == "DELETE" && len(parts) == 4 && parts[2] == "cfd_tunnel":
		if f.connected[parts[3]] {
			fail(1022, "Cannot delete tunnel because it has active connections")
			return
		}
		delete(f.tunnels, parts[3])
		delete(f.routes, parts[3])
		ok(map[string]any{})
	case r.Method == "GET" && r.URL.Path == "/zones/zone/dns_records":
		recs := []dnsRecord{}
		if rec, found := f.dns[r.URL.Query().Get("name")]; found {
			recs = append(recs, rec)
		}
		ok(recs)
	case r.Method == "POST" && r.URL.Path == "/zones/zone/dns_records":
		rec := dnsRecord{ID: uuid.NewString(), Content: body["content"].(string), Comment: body["comment"].(string)}
		if body["proxied"] != true || body["type"] != "CNAME" {
			fail(1, "want a proxied CNAME")
			return
		}
		f.dns[body["name"].(string)] = rec
		ok(rec)
	case r.Method == "PATCH" && len(parts) == 4 && parts[2] == "dns_records":
		for name, rec := range f.dns {
			if rec.ID == parts[3] {
				rec.Content, rec.Comment = body["content"].(string), body["comment"].(string)
				f.dns[name] = rec
			}
		}
		ok(map[string]any{})
	case r.Method == "DELETE" && len(parts) == 4 && parts[2] == "dns_records":
		for name, rec := range f.dns {
			if rec.ID == parts[3] {
				delete(f.dns, name)
			}
		}
		ok(map[string]any{"id": parts[3]})
	default:
		fail(7003, "No route for the URI")
	}
}

func (f *fakeCloudflare) snapshot() (tunnels int, routes map[string]string, dns map[string]dnsRecord) {
	f.mu.Lock()
	defer f.mu.Unlock()
	routes, dns = map[string]string{}, map[string]dnsRecord{}
	for k, v := range f.routes {
		routes[k] = v
	}
	for k, v := range f.dns {
		dns[k] = v
	}
	return len(f.tunnels), routes, dns
}

func TestRemoteAddresses(t *testing.T) {
	pool := testPool(t)
	s := NewStore(pool)
	ctx := context.Background()
	key, err := s.SigningKey(ctx)
	if err != nil {
		t.Fatal(err)
	}
	fake, cf := newFakeCloudflare(t)
	srv := httptest.NewServer(NewServer(pool, s, NewTokens(strings.Repeat("k", 32), time.Hour), &recorder{},
		LicenseConfig{Key: key}, []string{"*"}, WithRemoteAddresses(cf)))
	t.Cleanup(srv.Close)

	newShop := func(name string) (uuid.UUID, string) {
		token, hash, err := NewInstallationToken()
		if err != nil {
			t.Fatal(err)
		}
		id, err := s.CreateInstallation(ctx, name, "", hash)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM installations WHERE id = $1`, id) })
		return id, token
	}
	heartbeat := func(token string, port int) *Remote {
		t.Helper()
		body, _ := json.Marshal(telemetry.Heartbeat{DBOK: true, Version: "1.4.0", StartedAt: time.Now(), RemotePort: port})
		req, _ := http.NewRequest(http.MethodPost, srv.URL+"/control/v1/ingest/heartbeat", bytes.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+token)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var reply struct {
			Remote *Remote `json:"remote"`
		}
		if res.StatusCode != http.StatusOK || json.NewDecoder(res.Body).Decode(&reply) != nil {
			t.Fatalf("heartbeat: %s", res.Status)
		}
		return reply.Remote
	}
	// The address is made in the background: later heartbeats carry it.
	waitFor := func(token string, port int, want func(*Remote) bool) *Remote {
		t.Helper()
		deadline := time.Now().Add(5 * time.Second)
		for {
			if r := heartbeat(token, port); r != nil && want(r) {
				return r
			}
			if time.Now().After(deadline) {
				t.Fatal("no remote address in the heartbeat reply")
			}
			time.Sleep(50 * time.Millisecond)
		}
	}

	// A server that can't run a tunnel (an older version, or hosted on the
	// VPS) gets nothing, and nothing is made.
	mama, mamaToken := newShop("Mama's Duka " + uuid.NewString()[:4])
	if r := heartbeat(mamaToken, 0); r != nil {
		t.Fatalf("remote for a server without cloudflared: %+v", r)
	}
	if n, _, _ := fake.snapshot(); n != 0 {
		t.Fatalf("%d tunnels made for it", n)
	}

	r := waitFor(mamaToken, 8080, func(*Remote) bool { return true })
	host := strings.TrimPrefix(r.URL, "https://")
	if !strings.HasPrefix(host, "mamas-duka-") || !strings.HasSuffix(host, ".nkflow.test") || !strings.HasPrefix(r.Token, "token-") {
		t.Fatalf("remote %+v", r)
	}
	tunnel := strings.TrimPrefix(r.Token, "token-")
	n, routes, dns := fake.snapshot()
	if n != 1 || routes[tunnel] != host+" http://localhost:8080" {
		t.Fatalf("tunnels %d, route %q", n, routes[tunnel])
	}
	if dns[host].Content != tunnel+".cfargotunnel.com" || dns[host].Comment != comment(mama) {
		t.Fatalf("dns %+v", dns[host])
	}
	if got, _ := s.RemoteURL(ctx, mama); got != r.URL {
		t.Fatalf("console shows %q", got)
	}

	// A name someone else has in the zone is left alone.
	fake.mu.Lock()
	fake.dns["kiosk.nkflow.test"] = dnsRecord{ID: "manual", Content: "vps.example"}
	fake.mu.Unlock()
	_, kioskToken := newShop("Kiosk")
	if r := waitFor(kioskToken, 8080, func(*Remote) bool { return true }); r.URL != "https://kiosk-2.nkflow.test" {
		t.Fatalf("kiosk got %s", r.URL)
	}

	// The server moved to another port: the same tunnel, routed there.
	r2 := waitFor(mamaToken, 8081, func(*Remote) bool { return true })
	if _, routes, _ := fake.snapshot(); r2.Token != r.Token || routes[tunnel] != host+" http://localhost:8081" {
		t.Fatalf("after the port changed: %+v, route %q", r2, routes[tunnel])
	}

	// The shop moved to a new PC: a new tunnel under the same name; the old
	// one goes once the old PC lets go of it.
	fake.mu.Lock()
	fake.connected[tunnel] = true
	fake.mu.Unlock()
	newToken, newHash, _ := NewInstallationToken()
	if err := s.RotateToken(ctx, mama, newHash); err != nil {
		t.Fatal(err)
	}
	moved := waitFor(newToken, 8080, func(x *Remote) bool { return x.Token != r.Token })
	if moved.URL != r.URL {
		t.Fatalf("the address changed when the shop moved: %s → %s", r.URL, moved.URL)
	}
	newTunnel := strings.TrimPrefix(moved.Token, "token-")
	if _, _, dns := fake.snapshot(); dns[host].Content != newTunnel+".cfargotunnel.com" {
		t.Fatalf("dns still points at %s", dns[host].Content)
	}
	var stale int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM stale_tunnels WHERE tunnel_id = $1`, tunnel).Scan(&stale)
	if stale != 1 {
		t.Fatal("the old tunnel isn't listed for deletion while the old PC is connected")
	}
	fake.mu.Lock()
	fake.connected[tunnel] = false
	fake.mu.Unlock()
	h := &remotes{cf: cf, store: s, retry: map[uuid.UUID]time.Time{}}
	h.sweep(ctx)
	if fake.tunnels[tunnel] != "" {
		t.Fatal("the old tunnel wasn't deleted once the old PC disconnected")
	}

	// Deleting the shop removes its name and its tunnel.
	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/control/v1/installations/"+mama.String(), nil)
	devToken, _, _ := NewTokens(strings.Repeat("k", 32), time.Hour).Issue(uuid.New())
	req.Header.Set("Authorization", "Bearer "+devToken)
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != http.StatusNoContent {
		t.Fatalf("delete: %v %v", res, err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for {
		_, _, dns := fake.snapshot()
		fake.mu.Lock()
		_, tunnelLeft := fake.tunnels[newTunnel]
		fake.mu.Unlock()
		if _, named := dns[host]; !named && !tunnelLeft {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("after deleting the shop: name kept %v, tunnel kept %v", dns[host], tunnelLeft)
		}
		time.Sleep(50 * time.Millisecond)
	}
}
