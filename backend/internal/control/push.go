package control

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

// WithPusher delivers shops' phone alerts; without it shops are told push
// isn't set up, and nothing is sent.
func WithPusher(p Pusher) Option { return func(h *Handler) { h.pusher = p } }

// pushPerHour caps how many alerts one shop may send.
const pushPerHour = 120

// pushLimiter counts each shop's alerts over the last hour.
type pushLimiter struct {
	mu   sync.Mutex
	sent map[uuid.UUID][]time.Time
}

func (l *pushLimiter) allow(id uuid.UUID, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.sent == nil {
		l.sent = map[uuid.UUID][]time.Time{}
	}
	recent := l.sent[id][:0]
	for _, t := range l.sent[id] {
		if now.Sub(t) < time.Hour {
			recent = append(recent, t)
		}
	}
	if len(recent) >= pushPerHour {
		l.sent[id] = recent
		return false
	}
	l.sent[id] = append(recent, now)
	return true
}

// InstallationByToken finds the shop a token belongs to.
func (s *Store) InstallationByToken(ctx context.Context, tokenHash string) (uuid.UUID, error) {
	var id uuid.UUID
	err := s.pool.QueryRow(ctx, `SELECT id FROM installations WHERE token_hash = $1`, tokenHash).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return uuid.Nil, ErrUnknownToken
	}
	return id, err
}

// Push is POST /control/v1/ingest/push: a shop's server sends an alert for
// its owner's and managers' phones, and this delivers it through Firebase.
func (hd *Handler) Push(w http.ResponseWriter, r *http.Request) error {
	token := bearer(r)
	if token == "" {
		return httpx.Unauthorized("installation token required")
	}
	id, err := hd.store.InstallationByToken(r.Context(), HashToken(token))
	if errors.Is(err, ErrUnknownToken) {
		return &httpx.Error{Status: http.StatusUnauthorized, Code: "unknown_installation",
			Message: "This server is no longer connected to NK Flow."}
	}
	if err != nil {
		return err
	}
	var m PushMessage
	if err := httpx.Decode(r, &m); err != nil {
		return err
	}
	m.Title, m.Body = strings.TrimSpace(m.Title), strings.TrimSpace(m.Body)
	switch {
	case m.Title == "" || len(m.Title) > 200 || len(m.Body) > 1000:
		return httpx.BadRequest("a title (up to 200 characters) and a body (up to 1000) are required")
	case len(m.Tokens) == 0 || len(m.Tokens) > 50:
		return httpx.BadRequest("send to between 1 and 50 phones")
	case len(m.Data) > 10 || len(m.Tag) > 100:
		return httpx.BadRequest("too much data")
	}
	if m.Kind == "" {
		m.Kind = "stock"
	}
	kind, ok := pushKinds[m.Kind]
	if !ok {
		return httpx.BadRequest("kind must be stock or sales")
	}

	// The shop's plan must include this kind of phone alert, and not be locked.
	sub, name, err := hd.store.Subscription(r.Context(), id)
	if err != nil {
		return err
	}
	now := hd.now()
	state := sub.Entitlement(id, name, hd.lic.Support, now).Evaluate(now, hd.lic.Location)
	if !state.Has(kind.feature) {
		return &httpx.Error{Status: http.StatusForbidden, Code: "plan_feature", Message: kind.upsell}
	}
	if state.Locked {
		return &httpx.Error{Status: http.StatusPaymentRequired, Code: "locked", Message: "This shop's subscription is locked."}
	}

	if hd.pusher == nil {
		return httpx.JSON(w, http.StatusOK, PushResult{Configured: false, Invalid: []string{}})
	}
	if !hd.pushes.allow(id, now) {
		return &httpx.Error{Status: http.StatusTooManyRequests, Code: "rate_limited", Message: "Too many alerts this hour."}
	}
	res, err := hd.pusher.Push(r.Context(), m)
	if err != nil {
		slog.WarnContext(r.Context(), "push", "installation", name, "err", err)
		return &httpx.Error{Status: http.StatusBadGateway, Code: "push_failed", Message: "Couldn't reach Firebase."}
	}
	if res.Invalid == nil {
		res.Invalid = []string{}
	}
	slog.InfoContext(r.Context(), "push sent", "installation", name, "sent", res.Sent, "invalid", len(res.Invalid))
	return httpx.JSON(w, http.StatusOK, res)
}
