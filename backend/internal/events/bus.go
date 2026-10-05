package events

import (
	"context"
	"encoding/json"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// Channel is the Postgres NOTIFY channel events travel on.
const Channel = "app_events"

// Bus publishes events through Postgres and relays what it hears to a Hub.
// A nil *Bus is valid and drops everything, which keeps stores usable in
// tests without one.
type Bus struct {
	pool *pgxpool.Pool
	hub  *Hub
}

func NewBus(pool *pgxpool.Pool, hub *Hub) *Bus { return &Bus{pool: pool, hub: hub} }

// Publish sends an event to every API replica. It is best effort: call it
// after the change has committed, and a failure is only logged, because the
// dashboard re-fetches its figures anyway.
func (b *Bus) Publish(ctx context.Context, typ string, data any) {
	if b == nil {
		return
	}
	raw, err := json.Marshal(data)
	if err == nil {
		raw, err = json.Marshal(Event{Type: typ, Data: raw})
	}
	if err != nil {
		slog.ErrorContext(ctx, "encode event", "type", typ, "err", err)
		return
	}
	// The request may be finishing; don't let its cancellation drop the event.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
	defer cancel()
	if _, err := b.pool.Exec(ctx, `SELECT pg_notify($1, $2)`, Channel, string(raw)); err != nil {
		slog.ErrorContext(ctx, "publish event", "type", typ, "err", err)
	}
}

// Listen relays notifications to the hub until ctx is cancelled,
// reconnecting with backoff when the connection drops.
func (b *Bus) Listen(ctx context.Context) {
	backoff := time.Second
	for ctx.Err() == nil {
		start := time.Now()
		err := b.listenOnce(ctx)
		if ctx.Err() != nil {
			return
		}
		if time.Since(start) > time.Minute {
			backoff = time.Second
		}
		slog.Warn("event listener disconnected; retrying", "err", err, "in", backoff.String())
		select {
		case <-ctx.Done():
			return
		case <-time.After(backoff):
		}
		backoff = min(backoff*2, 30*time.Second)
	}
}

func (b *Bus) listenOnce(ctx context.Context) error {
	pooled, err := b.pool.Acquire(ctx)
	if err != nil {
		return err
	}
	// LISTEN state lives on the connection; take it out of the pool for good.
	conn := pooled.Hijack()
	defer conn.Close(context.WithoutCancel(ctx))

	if _, err := conn.Exec(ctx, "LISTEN "+Channel); err != nil {
		return err
	}
	for {
		n, err := conn.WaitForNotification(ctx)
		if err != nil {
			return err
		}
		var e Event
		if err := json.Unmarshal([]byte(n.Payload), &e); err != nil || e.Type == "" {
			slog.Warn("ignoring malformed event", "payload", n.Payload)
			continue
		}
		b.hub.Broadcast(e)
	}
}
