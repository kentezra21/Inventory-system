// Package events pushes live updates (sales, low stock, offline syncs) to the
// owner/manager dashboard over Server-Sent Events.
//
// Publishers send events through Postgres NOTIFY on one channel; every API
// replica LISTENs on it and fans what it hears out to its own SSE clients
// through an in-process Hub. With a single replica the round trip through
// Postgres costs a millisecond and keeps one code path.
package events

import (
	"encoding/json"
	"sync"
)

// Event types sent on the stream.
const (
	SaleCreated   = "sale.created"
	StockLow      = "stock.low"
	SyncCompleted = "sync.completed"
)

// Event is one message on the stream. Data is the JSON payload.
type Event struct {
	Type string          `json:"type"`
	Data json.RawMessage `json:"data"`
}

// subscriberBuffer is how many events a slow client may fall behind before
// it is dropped. Dropped clients reconnect and re-fetch the reports.
const subscriberBuffer = 64

// Hub fans events out to the clients connected to this process.
type Hub struct {
	mu   sync.Mutex
	subs map[chan Event]struct{}
}

func NewHub() *Hub { return &Hub{subs: map[chan Event]struct{}{}} }

// Subscribe returns a channel of events and a function to stop receiving
// them. The channel is closed when the subscriber is cancelled or falls too
// far behind.
func (h *Hub) Subscribe() (<-chan Event, func()) {
	ch := make(chan Event, subscriberBuffer)
	h.mu.Lock()
	h.subs[ch] = struct{}{}
	h.mu.Unlock()
	return ch, func() { h.remove(ch) }
}

func (h *Hub) remove(ch chan Event) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if _, ok := h.subs[ch]; ok {
		delete(h.subs, ch)
		close(ch)
	}
}

// Broadcast delivers e to every subscriber without blocking.
func (h *Hub) Broadcast(e Event) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for ch := range h.subs {
		select {
		case ch <- e:
		default:
			delete(h.subs, ch)
			close(ch)
		}
	}
}

// Subscribers is the number of connected clients.
func (h *Hub) Subscribers() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.subs)
}
