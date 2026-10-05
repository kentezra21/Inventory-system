package events

import (
	"fmt"
	"log/slog"
	"net/http"
	"time"
)

// Heartbeat is how often an idle stream sends a comment line, so proxies
// keep the connection open and clients notice a dead one.
const Heartbeat = 25 * time.Second

type Handler struct {
	hub       *Hub
	heartbeat time.Duration
}

func NewHandler(hub *Hub) *Handler { return &Handler{hub: hub, heartbeat: Heartbeat} }

// Stream serves GET /events/stream as text/event-stream. It starts with a
// "ready" event, then relays every published event until the client goes
// away. There is no replay: after a reconnect, clients re-fetch their figures.
func (h *Handler) Stream(w http.ResponseWriter, r *http.Request) error {
	rc := http.NewResponseController(w)
	// The server's read timeout is meant for requests, not hour-long streams.
	_ = rc.SetReadDeadline(time.Time{})
	_ = rc.SetWriteDeadline(time.Time{})
	events, cancel := h.hub.Subscribe()
	defer cancel()

	hdr := w.Header()
	hdr.Set("Content-Type", "text/event-stream")
	hdr.Set("Cache-Control", "no-cache")
	hdr.Set("Connection", "keep-alive")
	hdr.Set("X-Accel-Buffering", "no") // nginx: don't buffer the stream
	w.WriteHeader(http.StatusOK)

	// retry: tells EventSource how long to wait before reconnecting.
	if _, err := fmt.Fprintf(w, "retry: 3000\nevent: ready\ndata: {}\n\n"); err != nil {
		return nil
	}
	if err := rc.Flush(); err != nil {
		slog.ErrorContext(r.Context(), "event stream cannot flush", "err", err)
		return nil
	}

	ticker := time.NewTicker(h.heartbeat)
	defer ticker.Stop()
	for {
		var err error
		select {
		case <-r.Context().Done():
			return nil
		case e, ok := <-events:
			if !ok {
				// Fell too far behind; the client reconnects and catches up.
				return nil
			}
			_, err = fmt.Fprintf(w, "event: %s\ndata: %s\n\n", e.Type, e.Data)
		case <-ticker.C:
			_, err = fmt.Fprint(w, ": ping\n\n")
		}
		if err == nil {
			err = rc.Flush()
		}
		if err != nil {
			return nil // client went away
		}
	}
}
