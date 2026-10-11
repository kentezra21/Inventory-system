// Package push sends the shop's low-stock alerts to the owner's and
// managers' phones (Pro: "Low-stock phone alerts").
//
// Phones register their Firebase token with this server. When stock runs
// low, the Relay passes the alert to the NK Flow control plane, which holds
// the Firebase credentials and delivers it: the phone gets it anywhere, even
// with the app closed. Shops never hold Firebase secrets.
package push

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/events"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// Store keeps the phones that get alerts.
type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// Register records token for user; a token moving to another user (someone
// else signed in on the phone) follows them.
func (s *Store) Register(ctx context.Context, user uuid.UUID, token, platform string) error {
	_, err := s.pool.Exec(ctx, `
		INSERT INTO push_devices (token, user_id, platform) VALUES ($1, $2, $3)
		ON CONFLICT (token) DO UPDATE SET user_id = $2, platform = $3, last_seen_at = now()`, token, user, platform)
	return err
}

// Unregister forgets token (the phone signed out).
func (s *Store) Unregister(ctx context.Context, user uuid.UUID, token string) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM push_devices WHERE token = $1 AND user_id = $2`, token, user)
	return err
}

// Recipients are the tokens of active owners, admins and managers.
func (s *Store) Recipients(ctx context.Context) ([]string, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT d.token FROM push_devices d JOIN users u ON u.id = d.user_id
		WHERE u.active AND u.role IN ('owner', 'admin', 'manager')
		ORDER BY d.last_seen_at DESC LIMIT 50`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var t string
		if err := rows.Scan(&t); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// Remove drops tokens Firebase says are no longer valid (app removed).
func (s *Store) Remove(ctx context.Context, tokens []string) error {
	if len(tokens) == 0 {
		return nil
	}
	_, err := s.pool.Exec(ctx, `DELETE FROM push_devices WHERE token = ANY($1)`, tokens)
	return err
}

// claim reports whether key may be sent now: true at most once per window,
// across every server replica.
func (s *Store) claim(ctx context.Context, key string, now time.Time, window time.Duration) (bool, error) {
	tag, err := s.pool.Exec(ctx, `
		INSERT INTO push_sent (key, sent_at) VALUES ($1, $2)
		ON CONFLICT (key) DO UPDATE SET sent_at = $2 WHERE push_sent.sent_at < $3`, key, now, now.Add(-window))
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() == 1, nil
}

// Handler lets the apps register their phone.
type Handler struct{ store *Store }

func NewHandler(store *Store) *Handler { return &Handler{store: store} }

type deviceInput struct {
	Token    string `json:"token"`
	Platform string `json:"platform"`
}

// Register is POST /push/devices.
func (h *Handler) Register(w http.ResponseWriter, r *http.Request) error {
	p, _ := auth.PrincipalFrom(r.Context())
	var in deviceInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	in.Token = strings.TrimSpace(in.Token)
	if in.Token == "" || len(in.Token) > 4096 {
		return httpx.BadRequest("token is required")
	}
	if in.Platform != "android" && in.Platform != "ios" {
		return httpx.BadRequest("platform must be android or ios")
	}
	if err := h.store.Register(r.Context(), p.UserID, in.Token, in.Platform); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// Unregister is DELETE /push/devices.
func (h *Handler) Unregister(w http.ResponseWriter, r *http.Request) error {
	p, _ := auth.PrincipalFrom(r.Context())
	var in deviceInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if err := h.store.Unregister(r.Context(), p.UserID, strings.TrimSpace(in.Token)); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

// Message is one alert as the control plane receives it.
type Message struct {
	Tokens []string          `json:"tokens"`
	Title  string            `json:"title"`
	Body   string            `json:"body"`
	Tag    string            `json:"tag"` // a newer alert with the same tag replaces the older one
	Data   map[string]string `json:"data"`
}

// Result is the control plane's answer.
type Result struct {
	// Configured is false until the control plane has Firebase credentials.
	Configured bool     `json:"configured"`
	Sent       int      `json:"sent"`
	Invalid    []string `json:"invalid"`
}

// Licensing is the part of the entitlement the relay needs.
type Licensing interface {
	State() license.State
}

// Connection gives the control plane's address and this shop's token; both
// empty while the shop isn't connected.
type Connection func() (url, token string)

// Relay turns stock.low events into pushes.
type Relay struct {
	store  *Store
	lic    Licensing
	conn   Connection
	client *http.Client
	now    func() time.Time
	// Window is how long one product's alert stays quiet after being sent.
	Window time.Duration
}

func NewRelay(store *Store, lic Licensing, conn Connection) *Relay {
	return &Relay{store: store, lic: lic, conn: conn, client: &http.Client{Timeout: 20 * time.Second},
		now: time.Now, Window: 30 * time.Minute}
}

// Run sends alerts for the events the hub hears until ctx ends.
func (r *Relay) Run(ctx context.Context, hub *events.Hub) {
	for ctx.Err() == nil {
		ch, stop := hub.Subscribe()
		r.consume(ctx, ch)
		stop()
	}
}

func (r *Relay) consume(ctx context.Context, ch <-chan events.Event) {
	for {
		select {
		case <-ctx.Done():
			return
		case e, ok := <-ch:
			if !ok {
				return // dropped for falling behind: subscribe again
			}
			if e.Type != events.StockLow {
				continue
			}
			var s events.Stock
			if err := json.Unmarshal(e.Data, &s); err != nil {
				continue
			}
			if err := r.Alert(ctx, s); err != nil {
				slog.WarnContext(ctx, "push alert", "product", s.Name, "err", err)
			}
		}
	}
}

// Alert pushes one low-stock alert, if the shop's plan has phone alerts,
// it's connected, and someone's phone is registered.
func (r *Relay) Alert(ctx context.Context, s events.Stock) error {
	state := r.lic.State()
	if !state.Has(license.FeatureLowStockPush) || state.Locked {
		return nil
	}
	url, token := r.conn()
	if url == "" || token == "" {
		return nil
	}
	tokens, err := r.store.Recipients(ctx)
	if err != nil || len(tokens) == 0 {
		return err
	}
	if ok, err := r.store.claim(ctx, "stock:"+s.ProductID.String()+":"+s.Status, r.now(), r.Window); err != nil || !ok {
		return err
	}
	m := stockMessage(state.ShopName, s)
	m.Tokens = tokens
	res, err := r.send(ctx, url, token, m)
	if err != nil {
		return err
	}
	if !res.Configured {
		slog.InfoContext(ctx, "push alerts aren't set up on the control plane yet", "product", s.Name)
	}
	return r.store.Remove(ctx, res.Invalid)
}

func stockMessage(shop string, s events.Stock) Message {
	title := s.Name + " is running low"
	body := fmt.Sprintf("%s left (reorder at %s).", qty(s.Qty), qty(s.ReorderLevel))
	if s.Status == "out" {
		title = s.Name + " is out of stock"
		body = "None left on the shelf."
	}
	if shop != "" {
		body = shop + ": " + body
	}
	return Message{
		Title: title,
		Body:  body,
		Tag:   "stock-" + s.ProductID.String(),
		Data:  map[string]string{"type": events.StockLow, "product_id": s.ProductID.String(), "status": s.Status},
	}
}

func qty(q float64) string { return strconv.FormatFloat(q, 'f', -1, 64) }

func (r *Relay) send(ctx context.Context, url, token string, m Message) (Result, error) {
	var res Result
	body, err := json.Marshal(m)
	if err != nil {
		return res, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url+"/control/v1/ingest/push", bytes.NewReader(body))
	if err != nil {
		return res, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+token)
	resp, err := r.client.Do(req)
	if err != nil {
		return res, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return res, fmt.Errorf("control plane answered %s", resp.Status)
	}
	return res, json.NewDecoder(resp.Body).Decode(&res)
}
