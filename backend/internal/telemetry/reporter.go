package telemetry

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"runtime"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// ErrRevoked means the control plane no longer knows this server's token:
// the shop was activated on another server, or removed.
var ErrRevoked = errors.New("installation token revoked")

// Heartbeat is what a shop's API sends the control plane every minute. Its
// arrival is what tells the developer the shop is up.
type Heartbeat struct {
	Version   string    `json:"version"`
	StartedAt time.Time `json:"started_at"`
	SentAt    time.Time `json:"sent_at"`
	DBOK      bool      `json:"db_ok"`
	DBLatency float64   `json:"db_latency_ms"`
	GoVersion string    `json:"go_version"`
	Usage     Usage     `json:"usage"`
	Events    []Event   `json:"events"`
	// Devices registered for scanning, and the billing state the shop is
	// enforcing, so the developer sees what the shop sees.
	Devices int    `json:"devices"`
	License string `json:"license"`
	// RemotePort is the port this server listens on when it can run a
	// Cloudflare tunnel (cloudflared is installed next to it); 0 when it
	// can't, or is hosted behind the developer's own tunnel. The reply then
	// carries the shop's remote address.
	RemotePort int `json:"remote_port,omitempty"`
}

// Licensing is the shop's entitlement manager, as the reporter needs it.
type Licensing interface {
	State() license.State
	Save(ctx context.Context, s license.Signed) error
	DeviceCount(ctx context.Context) (int, error)
	Persist(ctx context.Context)
}

// Reporter sends heartbeats to the control plane. Problems reported by the
// apps stay in the shop's database until the control plane accepts them, so
// nothing is lost while either side is offline.
type Reporter struct {
	url, token, version string
	pool                *pgxpool.Pool
	store               *Store
	lic                 Licensing
	client              *http.Client
	interval            time.Duration
	started             time.Time
	now                 func() time.Time
	// OnRevoked runs once if the control plane disowns the token; Run then stops.
	OnRevoked func()
	// RemotePort is sent in heartbeats (see Heartbeat.RemotePort); OnRemote
	// gets the remote address the replies carry.
	RemotePort int
	OnRemote   func(url, token string)
}

func NewReporter(controlURL, token, version string, pool *pgxpool.Pool, store *Store, lic Licensing) *Reporter {
	return &Reporter{
		url: controlURL + "/control/v1/ingest/heartbeat", token: token, version: version,
		pool: pool, store: store, lic: lic,
		client:   &http.Client{Timeout: 15 * time.Second},
		interval: time.Minute,
		started:  time.Now(),
		now:      time.Now,
	}
}

// Run sends a heartbeat straight away and then every interval until ctx ends.
func (r *Reporter) Run(ctx context.Context) {
	slog.Info("reporting to control plane", "url", r.url)
	t := time.NewTicker(r.interval)
	defer t.Stop()
	failures := 0
	for {
		err := r.Send(ctx)
		if errors.Is(err, ErrRevoked) {
			if r.OnRevoked != nil {
				r.OnRevoked()
			}
			return
		}
		if err != nil {
			failures++
			// Log the first failure and then every 10th, not one line a minute.
			if failures == 1 || failures%10 == 0 {
				slog.Warn("heartbeat failed", "err", err, "failures", failures)
			}
		} else {
			if failures > 0 {
				slog.Info("heartbeat back", "after_failures", failures)
			}
			failures = 0
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Send builds and posts one heartbeat.
func (r *Reporter) Send(ctx context.Context) error {
	now := r.now()
	hb := Heartbeat{Version: r.version, StartedAt: r.started, SentAt: now, GoVersion: runtime.Version()}

	pingCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	start := time.Now()
	hb.DBOK = r.pool.Ping(pingCtx) == nil
	cancel()
	hb.DBLatency = float64(time.Since(start).Microseconds()) / 1000

	if hb.DBOK {
		var err error
		if hb.Usage, err = r.store.Usage(ctx, now); err != nil {
			slog.Warn("usage for heartbeat", "err", err)
		}
		if hb.Events, err = r.store.Unshipped(ctx, 500); err != nil {
			slog.Warn("events for heartbeat", "err", err)
		}
	}
	if hb.Events == nil {
		hb.Events = []Event{}
	}
	hb.License = string(r.lic.State().Billing)
	hb.RemotePort = r.RemotePort
	if hb.DBOK {
		hb.Devices, _ = r.lic.DeviceCount(ctx)
	}

	body, err := json.Marshal(hb)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+r.token)
	res, err := r.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusUnauthorized {
		var e struct {
			Error struct {
				Code string `json:"code"`
			} `json:"error"`
		}
		_ = json.NewDecoder(io.LimitReader(res.Body, 1<<16)).Decode(&e)
		if e.Error.Code == "unknown_installation" {
			return ErrRevoked
		}
	}
	if res.StatusCode/100 != 2 {
		return fmt.Errorf("control plane answered %s", res.Status)
	}
	var reply struct {
		Entitlement *license.Signed `json:"entitlement"`
		Remote      *struct {
			URL   string `json:"url"`
			Token string `json:"token"`
		} `json:"remote"`
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&reply); err != nil {
		return fmt.Errorf("control plane reply: %w", err)
	}
	if reply.Entitlement != nil {
		if err := r.lic.Save(ctx, *reply.Entitlement); err != nil {
			// A reply that doesn't verify (wrong CONTROL_PUBLIC_KEY?) changes nothing.
			slog.Error("entitlement from the control plane rejected", "err", err)
		}
	}
	r.lic.Persist(ctx)
	if reply.Remote != nil && r.OnRemote != nil {
		r.OnRemote(reply.Remote.URL, reply.Remote.Token)
	}

	ids := make([]int64, len(hb.Events))
	for i, e := range hb.Events {
		ids[i] = e.ID
	}
	if err := r.store.MarkShipped(ctx, ids, now); err != nil {
		return fmt.Errorf("mark shipped: %w", err)
	}
	// Once a day is plenty, but it's cheap: keep 30 days.
	if now.Minute() == 0 {
		_ = r.store.Prune(ctx, now.AddDate(0, 0, -30))
	}
	return nil
}
