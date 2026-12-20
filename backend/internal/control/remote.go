package control

// Remote addresses. A shop that runs its own server (the Windows install)
// gets https://<shop>.<domain>, so its owner and managers reach its apps
// away from its Wi-Fi. The control plane makes a Cloudflare Tunnel for it
// and points the name at it; the shop's server runs cloudflared with the
// tunnel's token, which it gets in heartbeat replies. The shop dials out:
// nothing at the shop listens on the internet.
//
// A tunnel belongs to one activation. When a shop moves to another PC it
// gets a new tunnel under the same name, and the old one is deleted once the
// old PC lets go of it (Cloudflare refuses while it's connected).

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// Cloudflare manages tunnels and DNS names with an API token allowed
// "Account / Cloudflare Tunnel / Edit" and "Zone / DNS / Edit".
type Cloudflare struct {
	token, accountID, zoneID string
	// Domain is the zone shops' names go under, e.g. nkflow.tech.
	Domain string
	base   string
	client *http.Client
}

func NewCloudflare(token, accountID, zoneID, domain string) *Cloudflare {
	return &Cloudflare{token: token, accountID: accountID, zoneID: zoneID, Domain: strings.ToLower(domain),
		base: "https://api.cloudflare.com/client/v4", client: &http.Client{Timeout: 30 * time.Second}}
}

// call sends one API request and decodes its result into out.
func (c *Cloudflare) call(ctx context.Context, method, path string, body, out any) error {
	var r io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		r = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.base+path, r)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	var env struct {
		Success bool `json:"success"`
		Errors  []struct {
			Code    int    `json:"code"`
			Message string `json:"message"`
		} `json:"errors"`
		Result json.RawMessage `json:"result"`
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&env); err != nil {
		return fmt.Errorf("cloudflare %s %s: %s", method, path, res.Status)
	}
	if !env.Success {
		msgs := make([]string, 0, len(env.Errors))
		for _, e := range env.Errors {
			msgs = append(msgs, fmt.Sprintf("%d %s", e.Code, e.Message))
		}
		return fmt.Errorf("cloudflare %s %s: %s %s", method, path, res.Status, strings.Join(msgs, "; "))
	}
	if out != nil {
		return json.Unmarshal(env.Result, out)
	}
	return nil
}

func (c *Cloudflare) createTunnel(ctx context.Context, name string) (string, error) {
	var t struct {
		ID string `json:"id"`
	}
	err := c.call(ctx, http.MethodPost, "/accounts/"+c.accountID+"/cfd_tunnel",
		map[string]string{"name": name, "config_src": "cloudflare"}, &t)
	return t.ID, err
}

func (c *Cloudflare) tunnelToken(ctx context.Context, id string) (string, error) {
	var token string
	err := c.call(ctx, http.MethodGet, "/accounts/"+c.accountID+"/cfd_tunnel/"+id+"/token", nil, &token)
	return token, err
}

// route sends the tunnel's traffic for host to the shop server on its PC.
func (c *Cloudflare) route(ctx context.Context, id, host string, port int) error {
	return c.call(ctx, http.MethodPut, "/accounts/"+c.accountID+"/cfd_tunnel/"+id+"/configurations",
		map[string]any{"config": map[string]any{"ingress": []map[string]any{
			{"hostname": host, "service": fmt.Sprintf("http://localhost:%d", port)},
			{"service": "http_status:404"},
		}}}, nil)
}

func (c *Cloudflare) deleteTunnel(ctx context.Context, id string) error {
	return c.call(ctx, http.MethodDelete, "/accounts/"+c.accountID+"/cfd_tunnel/"+id, nil, nil)
}

type dnsRecord struct {
	ID      string `json:"id"`
	Content string `json:"content"`
	Comment string `json:"comment"`
}

// dnsRecord is the record named host, or nil.
func (c *Cloudflare) dnsRecord(ctx context.Context, host string) (*dnsRecord, error) {
	var recs []dnsRecord
	if err := c.call(ctx, http.MethodGet, "/zones/"+c.zoneID+"/dns_records?name="+url.QueryEscape(host), nil, &recs); err != nil {
		return nil, err
	}
	if len(recs) == 0 {
		return nil, nil
	}
	return &recs[0], nil
}

// pointDNS points host at the tunnel, making or changing its record, which
// comment marks as this shop's.
func (c *Cloudflare) pointDNS(ctx context.Context, host, tunnelID, comment string) error {
	rec := map[string]any{"type": "CNAME", "name": host, "content": tunnelID + ".cfargotunnel.com",
		"proxied": true, "ttl": 1, "comment": comment}
	existing, err := c.dnsRecord(ctx, host)
	if err != nil {
		return err
	}
	if existing == nil {
		return c.call(ctx, http.MethodPost, "/zones/"+c.zoneID+"/dns_records", rec, nil)
	}
	return c.call(ctx, http.MethodPatch, "/zones/"+c.zoneID+"/dns_records/"+existing.ID, rec, nil)
}

// removeDNS deletes host's record if it's the one comment marks.
func (c *Cloudflare) removeDNS(ctx context.Context, host, comment string) error {
	rec, err := c.dnsRecord(ctx, host)
	if err != nil || rec == nil || rec.Comment != comment {
		return err
	}
	return c.call(ctx, http.MethodDelete, "/zones/"+c.zoneID+"/dns_records/"+rec.ID, nil, nil)
}

// WithRemoteAddresses gives shops that run their own server a remote
// address through Cloudflare. Without it they only work on their Wi-Fi.
func WithRemoteAddresses(cf *Cloudflare) Option {
	return func(h *Handler) { h.remotes = &remotes{cf: cf, store: h.store, retry: map[uuid.UUID]time.Time{}} }
}

// Remote is a shop's remote address, as its heartbeat reply carries it.
type Remote struct {
	URL   string `json:"url"`
	Token string `json:"token"` // the tunnel's: the shop runs cloudflared with it
}

// remoteRow is what's kept about a shop's remote address.
type remoteRow struct {
	Host, TunnelID, TunnelToken, TokenHash string
	Port                                   int
}

func (s *Store) remote(ctx context.Context, id uuid.UUID) (*remoteRow, error) {
	var r remoteRow
	err := s.pool.QueryRow(ctx, `SELECT host, tunnel_id, tunnel_token, token_hash, port FROM shop_remotes
		WHERE installation_id = $1`, id).Scan(&r.Host, &r.TunnelID, &r.TunnelToken, &r.TokenHash, &r.Port)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	return &r, err
}

// RemoteURL is the shop's remote address, or "" when it has none.
func (s *Store) RemoteURL(ctx context.Context, id uuid.UUID) (string, error) {
	r, err := s.remote(ctx, id)
	if err != nil || r == nil {
		return "", err
	}
	return "https://" + r.Host, nil
}

func (s *Store) hostTaken(ctx context.Context, host string, id uuid.UUID) (bool, error) {
	var taken bool
	err := s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM shop_remotes WHERE host = $1 AND installation_id <> $2)`,
		host, id).Scan(&taken)
	return taken, err
}

// saveRemote keeps the shop's new tunnel, and lists the one it replaces for
// deletion.
func (s *Store) saveRemote(ctx context.Context, id uuid.UUID, r remoteRow, old *remoteRow) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	if _, err := tx.Exec(ctx, `
		INSERT INTO shop_remotes (installation_id, host, tunnel_id, tunnel_token, token_hash, port)
		VALUES ($1, $2, $3, $4, $5, $6)
		ON CONFLICT (installation_id) DO UPDATE SET host = $2, tunnel_id = $3, tunnel_token = $4, token_hash = $5,
			port = $6, created_at = now()`,
		id, r.Host, r.TunnelID, r.TunnelToken, r.TokenHash, r.Port); err != nil {
		return err
	}
	if old != nil && old.TunnelID != r.TunnelID {
		if _, err := tx.Exec(ctx, `INSERT INTO stale_tunnels (tunnel_id) VALUES ($1) ON CONFLICT DO NOTHING`,
			old.TunnelID); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

// dropRemote forgets the shop's remote address, keeping its tunnel for
// deletion, and returns it.
func (s *Store) dropRemote(ctx context.Context, id uuid.UUID) (*remoteRow, error) {
	r, err := s.remote(ctx, id)
	if err != nil || r == nil {
		return r, err
	}
	if _, err := s.pool.Exec(ctx, `INSERT INTO stale_tunnels (tunnel_id) VALUES ($1) ON CONFLICT DO NOTHING`,
		r.TunnelID); err != nil {
		return r, err
	}
	_, err = s.pool.Exec(ctx, `DELETE FROM shop_remotes WHERE installation_id = $1`, id)
	return r, err
}

// remotes makes and keeps shops' remote addresses.
type remotes struct {
	cf    *Cloudflare
	store *Store
	mu    sync.Mutex
	// retry is when a shop whose address couldn't be made is tried again;
	// a shop being worked on is in it too, so it isn't started twice.
	retry     map[uuid.UUID]time.Time
	lastSweep time.Time
}

// retryAfter is how long a failed attempt waits.
const retryAfter = 10 * time.Minute

// comment marks a DNS record as belonging to the shop.
func comment(id uuid.UUID) string { return "nkflow shop " + id.String() }

// forHeartbeat is the remote address to send the shop in its heartbeat
// reply: one made for its current activation (tokenHash). Without one, it
// starts making one in the background when the shop can run a tunnel (port
// > 0); the reply a minute later carries it.
func (rm *remotes) forHeartbeat(ctx context.Context, id uuid.UUID, name, tokenHash string, port int) *Remote {
	if port <= 0 {
		return nil
	}
	rm.mu.Lock()
	if time.Since(rm.lastSweep) > retryAfter {
		rm.lastSweep = time.Now()
		go rm.sweep(context.Background())
	}
	rm.mu.Unlock()
	r, err := rm.store.remote(ctx, id)
	if err != nil {
		slog.WarnContext(ctx, "remote address", "installation", name, "err", err)
		return nil
	}
	if r != nil && r.TokenHash == tokenHash && r.Port == port {
		return &Remote{URL: "https://" + r.Host, Token: r.TunnelToken}
	}
	rm.mu.Lock()
	if until, ok := rm.retry[id]; ok && time.Now().Before(until) {
		rm.mu.Unlock()
		return nil
	}
	rm.retry[id] = time.Now().Add(time.Hour) // working on it
	rm.mu.Unlock()

	go func() {
		ctx := context.Background()
		var err error
		if r != nil && r.TokenHash == tokenHash {
			// Same activation, the server moved to another port.
			if err = rm.cf.route(ctx, r.TunnelID, r.Host, port); err == nil {
				r.Port = port
				err = rm.store.saveRemote(ctx, id, *r, nil)
			}
		} else {
			err = rm.provision(ctx, id, name, tokenHash, port, r)
		}
		rm.mu.Lock()
		if err != nil {
			rm.retry[id] = time.Now().Add(retryAfter)
			slog.Warn("remote address not made", "installation", name, "err", err)
		} else {
			delete(rm.retry, id)
		}
		rm.mu.Unlock()
		rm.sweep(ctx)
	}()
	return nil
}

// provision makes a tunnel for the shop's current activation, under its
// existing name when it has one, and points the name at it.
func (rm *remotes) provision(ctx context.Context, id uuid.UUID, name, tokenHash string, port int, old *remoteRow) error {
	host := ""
	if old != nil {
		host = old.Host
	} else {
		var err error
		if host, err = rm.pickHost(ctx, id, name); err != nil {
			return err
		}
	}
	tunnelID, err := rm.cf.createTunnel(ctx, "nkflow-"+strings.SplitN(host, ".", 2)[0]+"-"+uuid.NewString()[:8])
	if err != nil {
		return err
	}
	token, err := rm.cf.tunnelToken(ctx, tunnelID)
	if err == nil {
		err = rm.cf.route(ctx, tunnelID, host, port)
	}
	if err == nil {
		err = rm.cf.pointDNS(ctx, host, tunnelID, comment(id))
	}
	if err == nil {
		err = rm.store.saveRemote(ctx, id, remoteRow{Host: host, TunnelID: tunnelID, TunnelToken: token,
			TokenHash: tokenHash, Port: port}, old)
	}
	if err != nil {
		_ = rm.cf.deleteTunnel(ctx, tunnelID) // half made: don't leave it behind
		return err
	}
	slog.Info("remote address made", "installation", name, "host", host)
	return nil
}

// reservedHosts are names that aren't for shops.
var reservedHosts = map[string]bool{"console": true, "www": true, "api": true, "vps": true, "get": true,
	"mail": true, "admin": true, "app": true, "status": true}

// pickHost is a free name under the domain from the shop's name: taken by
// no other shop, and with no DNS record but this shop's (hosted shops' and
// anything else in the zone keep theirs).
func (rm *remotes) pickHost(ctx context.Context, id uuid.UUID, name string) (string, error) {
	base := slug(name)
	for n := 1; n <= 50; n++ {
		label := base
		if n > 1 {
			label = fmt.Sprintf("%s-%d", base, n)
		}
		if reservedHosts[label] {
			continue
		}
		host := label + "." + rm.cf.Domain
		if taken, err := rm.store.hostTaken(ctx, host, id); err != nil {
			return "", err
		} else if taken {
			continue
		}
		rec, err := rm.cf.dnsRecord(ctx, host)
		if err != nil {
			return "", err
		}
		if rec == nil || rec.Comment == comment(id) {
			return host, nil
		}
	}
	return "", fmt.Errorf("no free name for %q", name)
}

// slug turns a shop's name into a DNS label: "Mama's Duka (Town)" →
// "mamas-duka-town".
func slug(name string) string {
	var b strings.Builder
	dash := false
	for _, r := range strings.ToLower(name) {
		switch {
		case r >= 'a' && r <= 'z' || r >= '0' && r <= '9':
			if dash && b.Len() > 0 {
				b.WriteByte('-')
			}
			b.WriteRune(r)
			dash = false
		case r == '\'' || r == '’':
		default:
			dash = true
		}
		if b.Len() >= 30 {
			break
		}
	}
	s := strings.Trim(b.String(), "-")
	if s == "" {
		return "shop"
	}
	return s
}

// release removes a deleted shop's name and lists its tunnel for deletion.
func (rm *remotes) release(ctx context.Context, id uuid.UUID) {
	r, err := rm.store.dropRemote(ctx, id)
	if err != nil || r == nil {
		return
	}
	go func() {
		ctx := context.Background()
		if err := rm.cf.removeDNS(ctx, r.Host, comment(id)); err != nil {
			slog.Warn("remote address: DNS record not removed", "host", r.Host, "err", err)
		}
		rm.sweep(ctx)
	}()
}

// sweep deletes the tunnels no shop uses any more. One still connected (a
// moved shop's old PC is on) stays listed and is tried again next time.
func (rm *remotes) sweep(ctx context.Context) {
	rows, err := rm.store.pool.Query(ctx, `SELECT tunnel_id FROM stale_tunnels ORDER BY since LIMIT 20`)
	if err != nil {
		return
	}
	ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return
	}
	for _, t := range ids {
		if err := rm.cf.deleteTunnel(ctx, t); err != nil {
			continue
		}
		_, _ = rm.store.pool.Exec(ctx, `DELETE FROM stale_tunnels WHERE tunnel_id = $1`, t)
	}
}
