// Package push sends the shop's alerts to the owner's and managers' phones:
// low stock (Pro: "Low-stock phone alerts") and sales (Pro: "Sales phone
// alerts").
//
// Phones register their Firebase token with this server. The Relay passes
// each alert to the NK Flow control plane, which holds the Firebase
// credentials and delivers it: the phone gets it anywhere, even with the app
// closed. Shops never hold Firebase secrets.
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
	"sync"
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

// Register records token for user, and whether the phone gets sales alerts:
// sales when given, otherwise as before, or for a new phone (or a phone
// someone else signed in on) the default for role: on for owners and
// admins, off for managers. It returns the phone's choice.
func (s *Store) Register(ctx context.Context, user uuid.UUID, role auth.Role, token, platform string, sales *bool) (bool, error) {
	def := role == auth.RoleOwner || role == auth.RoleAdmin
	var on bool
	err := s.pool.QueryRow(ctx, `
		INSERT INTO push_devices (token, user_id, platform, sales_alerts) VALUES ($1, $2, $3, COALESCE($4::boolean, $5::boolean))
		ON CONFLICT (token) DO UPDATE SET user_id = $2, platform = $3, last_seen_at = now(),
			sales_alerts = CASE WHEN $4::boolean IS NOT NULL THEN $4::boolean
				WHEN push_devices.user_id <> $2 THEN $5::boolean ELSE push_devices.sales_alerts END
		RETURNING sales_alerts`, token, user, platform, sales, def).Scan(&on)
	return on, err
}

// Unregister forgets token (the phone signed out).
func (s *Store) Unregister(ctx context.Context, user uuid.UUID, token string) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM push_devices WHERE token = $1 AND user_id = $2`, token, user)
	return err
}

// Kinds of alert.
const (
	KindStock = "stock"
	KindSales = "sales"
)

// Recipients are the tokens of active owners, admins and managers that get
// kind: every one for stock, those that chose sales alerts for sales.
func (s *Store) Recipients(ctx context.Context, kind string) ([]string, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT d.token FROM push_devices d JOIN users u ON u.id = d.user_id
		WHERE u.active AND u.role IN ('owner', 'admin', 'manager') AND ($1 <> 'sales' OR d.sales_alerts)
		ORDER BY d.last_seen_at DESC LIMIT 50`, kind)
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

// Today is how many sales the shop has made since midnight in loc, and
// their total.
func (s *Store) Today(ctx context.Context, now time.Time, loc *time.Location) (count int, cents int64, err error) {
	local := now.In(loc)
	midnight := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, loc)
	err = s.pool.QueryRow(ctx, `
		SELECT count(*), COALESCE(sum(total_cents), 0) FROM sales WHERE status = 'completed' AND created_at >= $1`,
		midnight).Scan(&count, &cents)
	return count, cents, err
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
	// Sales turns this phone's sales alerts on or off; left out, it keeps
	// its choice (a new phone gets its role's default).
	Sales *bool `json:"sales,omitempty"`
}

// Register is POST /push/devices: {"token", "platform", "sales"}. The reply
// says whether the phone gets sales alerts: {"sales": bool}.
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
	sales, err := h.store.Register(r.Context(), p.UserID, p.Role, in.Token, in.Platform, in.Sales)
	if err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusOK, map[string]bool{"sales": sales})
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
	// Kind is KindStock or KindSales: the plan feature it needs, and the
	// phone's notification channel.
	Kind string `json:"kind"`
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

// Relay turns stock.low and sale.created events into pushes.
type Relay struct {
	store  *Store
	lic    Licensing
	conn   Connection
	client *http.Client
	now    func() time.Time
	// Window is how long one product's alert stays quiet after being sent.
	Window time.Duration
	// SalesWindow is the least time between two sales alerts: the first sale
	// after a quiet spell is sent at once, the ones after it together.
	SalesWindow time.Duration
	// Location is the shop's time zone, for the day's total.
	Location *time.Location

	mu        sync.Mutex
	pending   []events.Sale
	lastSales time.Time
	flush     *time.Timer
}

func NewRelay(store *Store, lic Licensing, conn Connection) *Relay {
	return &Relay{store: store, lic: lic, conn: conn, client: &http.Client{Timeout: 20 * time.Second},
		now: time.Now, Window: 30 * time.Minute, SalesWindow: 3 * time.Minute, Location: time.UTC}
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
			switch e.Type {
			case events.StockLow:
				var s events.Stock
				if err := json.Unmarshal(e.Data, &s); err != nil {
					continue
				}
				if err := r.Alert(ctx, s); err != nil {
					slog.WarnContext(ctx, "push alert", "product", s.Name, "err", err)
				}
			case events.SaleCreated:
				var s events.Sale
				if err := json.Unmarshal(e.Data, &s); err == nil {
					r.queueSale(ctx, s)
				}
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
	tokens, err := r.store.Recipients(ctx, KindStock)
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

// queueSale holds a sale for the next sales alert, which goes out at once
// after a quiet spell, otherwise SalesWindow after the last one. It never
// waits for the network, so the relay keeps up with the event feed.
func (r *Relay) queueSale(ctx context.Context, s events.Sale) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.pending = append(r.pending, s)
	if r.flush != nil {
		return // an alert is already due
	}
	wait := max(r.lastSales.Add(r.SalesWindow).Sub(r.now()), 0)
	r.flush = time.AfterFunc(wait, func() {
		r.mu.Lock()
		batch := r.pending
		r.pending, r.flush, r.lastSales = nil, nil, r.now()
		r.mu.Unlock()
		if err := r.Sales(ctx, batch); err != nil {
			slog.WarnContext(ctx, "sales alert", "sales", len(batch), "err", err)
		}
	})
}

// Sales pushes one alert for sales, if the plan has sales phone alerts, the
// shop isn't locked and is connected, and a phone wants them.
func (r *Relay) Sales(ctx context.Context, sales []events.Sale) error {
	state := r.lic.State()
	if len(sales) == 0 || !state.Has(license.FeatureSalesPush) || state.Locked {
		return nil
	}
	url, token := r.conn()
	if url == "" || token == "" {
		return nil
	}
	tokens, err := r.store.Recipients(ctx, KindSales)
	if err != nil || len(tokens) == 0 {
		return err
	}
	now := r.now()
	count, cents, err := r.store.Today(ctx, now, r.Location)
	if err != nil {
		return err
	}
	m := salesMessage(state.ShopName, sales, count, cents, now.In(r.Location))
	m.Tokens = tokens
	res, err := r.send(ctx, url, token, m)
	if err != nil {
		return err
	}
	return r.store.Remove(ctx, res.Invalid)
}

// salesMessage: one sale names its amount and cashier; several are added
// up. Either way the body is the day's running total, and one notification
// a day is updated in place (its tag), so sales don't pile up on the phone.
func salesMessage(shop string, sales []events.Sale, count int, cents int64, today time.Time) Message {
	var total int64
	offline := true
	for _, s := range sales {
		total += s.TotalCents
		offline = offline && s.Offline
	}
	var title string
	switch {
	case len(sales) == 1 && sales[0].CashierName != "":
		title = fmt.Sprintf("Sale %s · %s", money(total), sales[0].CashierName)
	case len(sales) == 1:
		title = "Sale " + money(total)
	default:
		title = fmt.Sprintf("%d sales · %s", len(sales), money(total))
	}
	if offline {
		title += " (made offline)"
	}
	body := fmt.Sprintf("Today: %d %s, %s", count, plural(count, "sale", "sales"), money(cents))
	if shop != "" {
		body = shop + " · " + body
	}
	return Message{
		Kind:  KindSales,
		Title: title,
		Body:  body,
		Tag:   "sales-" + today.Format("2006-01-02"),
		Data:  map[string]string{"type": events.SaleCreated},
	}
}

// money is cents as 1,250.00.
func money(cents int64) string {
	sign := ""
	if cents < 0 {
		sign, cents = "-", -cents
	}
	whole := strconv.FormatInt(cents/100, 10)
	for i := len(whole) - 3; i > 0; i -= 3 {
		whole = whole[:i] + "," + whole[i:]
	}
	return fmt.Sprintf("%s%s.%02d", sign, whole, cents%100)
}

func plural(n int, one, many string) string {
	if n == 1 {
		return one
	}
	return many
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
		Kind:  KindStock,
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
