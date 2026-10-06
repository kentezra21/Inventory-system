package control

import (
	"context"
	"log/slog"
	"time"
)

// Monitor marks installations down when their heartbeats stop, and alerts.
type Monitor struct {
	store     *Store
	notifier  Notifier
	downAfter time.Duration
	every     time.Duration
	now       func() time.Time
}

func NewMonitor(store *Store, notifier Notifier, downAfter time.Duration) *Monitor {
	return &Monitor{store: store, notifier: notifier, downAfter: downAfter, every: 20 * time.Second, now: time.Now}
}

// Run checks until ctx ends. It also prunes old usage and errors hourly.
func (m *Monitor) Run(ctx context.Context) {
	t := time.NewTicker(m.every)
	defer t.Stop()
	lastPrune := time.Time{}
	for {
		m.Check(ctx)
		if now := m.now(); now.Sub(lastPrune) > time.Hour {
			if err := m.store.Prune(ctx, now.AddDate(0, 0, -120)); err != nil {
				slog.Warn("prune", "err", err)
			}
			lastPrune = now
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Check marks silent installations down once.
func (m *Monitor) Check(ctx context.Context) {
	down, err := m.store.MarkSilent(ctx, m.now().Add(-m.downAfter))
	if err != nil {
		slog.Error("monitor check", "err", err)
		return
	}
	for _, t := range down {
		slog.Warn("installation down", "installation", t.Name, "reason", t.Reason, "since", t.Since)
		m.notify(t)
	}
}

func (m *Monitor) notify(t Transition) {
	if a, ok := alertFor(t); ok {
		deliver(m.notifier, a)
	}
}
