package events

import (
	"bufio"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/kentezra21/inventory-system/backend/internal/db"
)

func TestHubBroadcastAndCancel(t *testing.T) {
	hub := NewHub()
	a, cancelA := hub.Subscribe()
	b, cancelB := hub.Subscribe()
	defer cancelB()

	hub.Broadcast(Event{Type: SaleCreated, Data: json.RawMessage(`{}`)})
	for _, ch := range []<-chan Event{a, b} {
		if e := <-ch; e.Type != SaleCreated {
			t.Fatalf("got %q", e.Type)
		}
	}

	cancelA()
	cancelA() // idempotent
	if _, ok := <-a; ok {
		t.Fatal("cancelled channel should be closed")
	}
	if n := hub.Subscribers(); n != 1 {
		t.Fatalf("subscribers = %d, want 1", n)
	}
}

func TestHubDropsSlowSubscriber(t *testing.T) {
	hub := NewHub()
	ch, cancel := hub.Subscribe()
	defer cancel()
	for range subscriberBuffer + 1 {
		hub.Broadcast(Event{Type: StockLow})
	}
	n := 0
	for range ch {
		n++
	}
	if n != subscriberBuffer {
		t.Fatalf("received %d before close, want %d", n, subscriberBuffer)
	}
	if hub.Subscribers() != 0 {
		t.Fatal("slow subscriber should be removed")
	}
}

func TestBecameLow(t *testing.T) {
	for _, tc := range []struct {
		before, after, reorder float64
		status                 string
		news                   bool
	}{
		{10, 5, 5, "low", true},  // reached the reorder level
		{10, 6, 5, "", false},    // still fine
		{4, 3, 5, "low", false},  // was already low
		{3, 0, 5, "out", true},   // low to out
		{0, -1, 5, "out", false}, // already out
		{0, 3, 5, "low", false},  // restocked a little: better, not news
		{1, 0, 0, "out", true},   // no reorder level: only running out counts
		{-2, 10, 5, "", false},   // restocked
	} {
		status, news := BecameLow(tc.before, tc.after, tc.reorder)
		if status != tc.status || news != tc.news {
			t.Errorf("BecameLow(%v, %v, %v) = %q, %v; want %q, %v",
				tc.before, tc.after, tc.reorder, status, news, tc.status, tc.news)
		}
	}
}

// readEvent reads one SSE message, skipping heartbeat comments.
func readEvent(t *testing.T, r *bufio.Reader) (typ, data string) {
	t.Helper()
	for {
		line, err := r.ReadString('\n')
		if err != nil {
			t.Fatal(err)
		}
		line = strings.TrimRight(line, "\n")
		switch {
		case strings.HasPrefix(line, "event: "):
			typ = strings.TrimPrefix(line, "event: ")
		case strings.HasPrefix(line, "data: "):
			data = strings.TrimPrefix(line, "data: ")
		case line == "" && typ != "":
			return typ, data
		}
	}
}

func TestStream(t *testing.T) {
	hub := NewHub()
	h := NewHandler(hub)
	h.heartbeat = 20 * time.Millisecond
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { _ = h.Stream(w, r) }))
	defer srv.Close()

	ctx, cancel := context.WithCancel(context.Background())
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, srv.URL, nil)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if ct := res.Header.Get("Content-Type"); ct != "text/event-stream" {
		t.Fatalf("content type %q", ct)
	}
	body := bufio.NewReader(res.Body)
	if typ, _ := readEvent(t, body); typ != "ready" {
		t.Fatalf("first event %q, want ready", typ)
	}

	// The stream sends heartbeats while idle.
	line, _ := body.ReadString('\n')
	if line != ": ping\n" {
		t.Fatalf("got %q, want a heartbeat", line)
	}

	hub.Broadcast(Event{Type: SaleCreated, Data: json.RawMessage(`{"total_cents":2500}`)})
	typ, data := readEvent(t, body)
	if typ != SaleCreated || data != `{"total_cents":2500}` {
		t.Fatalf("got %q %q", typ, data)
	}

	cancel()
	deadline := time.Now().Add(time.Second)
	for hub.Subscribers() > 0 {
		if time.Now().After(deadline) {
			t.Fatal("handler did not unsubscribe after the client left")
		}
		time.Sleep(5 * time.Millisecond)
	}
}

// Integration test: an event published through Postgres reaches the hub.
func TestBusRoundTrip(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	pool, err := db.Connect(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()

	hub := NewHub()
	ch, unsub := hub.Subscribe()
	defer unsub()
	bus := NewBus(pool, hub)
	go bus.Listen(ctx)

	// LISTEN starts asynchronously: publish until the first event arrives.
	tick := time.NewTicker(50 * time.Millisecond)
	defer tick.Stop()
	timeout := time.After(5 * time.Second)
	for {
		select {
		case e := <-ch:
			var s Sync
			if e.Type != SyncCompleted || json.Unmarshal(e.Data, &s) != nil || s.Created != 3 {
				t.Fatalf("got %+v", e)
			}
			return
		case <-tick.C:
			bus.Publish(ctx, SyncCompleted, Sync{Created: 3})
		case <-timeout:
			t.Fatal("no event received")
		}
	}
}

func TestNilBusPublishIsNoop(t *testing.T) {
	var b *Bus
	b.Publish(context.Background(), SaleCreated, nil)
}
