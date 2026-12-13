package telemetry

import (
	"net/http"
	"strings"
	"time"

	"github.com/kentezra21/inventory-system/backend/internal/auth"
	"github.com/kentezra21/inventory-system/backend/internal/httpx"
)

type Handler struct {
	store *Store
	now   func() time.Time
}

func NewHandler(store *Store) *Handler { return &Handler{store: store, now: time.Now} }

// ReportInput is what an app sends: that it's open (ping) and any problems
// it has buffered since its last report.
type ReportInput struct {
	App    App     `json:"app"`
	Ping   bool    `json:"ping"`
	Events []Event `json:"events"`
}

const (
	maxEvents     = 200
	maxMessageLen = 500
)

// Report is POST /telemetry. Any signed-in user may send one.
func (h *Handler) Report(w http.ResponseWriter, r *http.Request) error {
	p, ok := auth.PrincipalFrom(r.Context())
	if !ok {
		return httpx.Unauthorized("not authenticated")
	}
	var in ReportInput
	if err := httpx.Decode(r, &in); err != nil {
		return err
	}
	if !in.App.Valid() {
		return httpx.BadRequest(`app must be "pos" or "inventory"`)
	}
	if len(in.Events) > maxEvents {
		return httpx.BadRequest("too many events in one report")
	}
	now := h.now()
	for i := range in.Events {
		e := &in.Events[i]
		e.App = in.App
		if !e.Kind.Valid() {
			return httpx.BadRequest(`kind must be "network_error", "exception" or "user_report"`)
		}
		e.Message = strings.TrimSpace(e.Message)
		if e.Message == "" {
			return httpx.BadRequest("message is required")
		}
		if len(e.Message) > maxMessageLen {
			e.Message = e.Message[:maxMessageLen]
		}
		e.Count = max(e.Count, 1)
		// Clocks on tills drift; keep times sane.
		if e.LastAt.IsZero() || e.LastAt.After(now) {
			e.LastAt = now
		}
		if e.FirstAt.IsZero() || e.FirstAt.After(e.LastAt) {
			e.FirstAt = e.LastAt
		}
	}
	if in.Ping {
		if err := h.store.Ping(r.Context(), p.UserID, in.App, now); err != nil {
			return err
		}
	}
	if err := h.store.Record(r.Context(), p.UserID, in.Events); err != nil {
		return err
	}
	return httpx.JSON(w, http.StatusAccepted, map[string]int{"accepted": len(in.Events)})
}
