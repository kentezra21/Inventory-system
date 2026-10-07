// Package entitlement is the shop side of licensing: it keeps the entitlement
// the control plane signed, judges billing by the shop's own clock, locks the
// POS and the manager dashboard when payment lapses, and limits how many
// devices may scan and enter stock.
package entitlement

import (
	"context"
	"crypto/ed25519"
	"errors"
	"log/slog"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// Manager holds the shop's current entitlement.
type Manager struct {
	pool *pgxpool.Pool
	// pub verifies entitlements; nil means the shop isn't connected to a
	// control plane and runs unmanaged.
	pub ed25519.PublicKey
	loc *time.Location
	now func() time.Time

	mu sync.RWMutex
	// awaiting: connected to a control plane but not activated yet. The till
	// and the dashboard stay locked until the owner enters a sign-up code.
	awaiting bool
	current  license.Entitlement
	verified bool
	maxSeen  time.Time
	saved    time.Time // when maxSeen was last written
}

func NewManager(pool *pgxpool.Pool, pub ed25519.PublicKey, loc *time.Location) *Manager {
	m := &Manager{pool: pool, pub: pub, loc: loc, now: time.Now}
	if pub == nil {
		m.current = license.Unmanaged()
	} else {
		m.current = license.Pending()
	}
	return m
}

// Managed reports whether a control plane governs this shop.
func (m *Manager) Managed() bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.pub != nil || m.awaiting
}

// AwaitActivation marks a shop that has a control plane but no token yet.
func (m *Manager) AwaitActivation() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.awaiting, m.current, m.verified = true, license.Pending(), false
}

// Awaiting reports whether the shop still needs activating.
func (m *Manager) Awaiting() bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.awaiting
}

// Activated switches the shop to the control plane that just activated it:
// pub verifies its entitlements from now on (unless one is already set,
// as release builds pin it), and first is the first of them.
func (m *Manager) Activated(ctx context.Context, pub ed25519.PublicKey, first license.Signed) error {
	m.mu.Lock()
	if m.pub == nil {
		m.pub = pub
	}
	m.awaiting = false
	m.mu.Unlock()
	return m.Save(ctx, first)
}

// Disconnected is the control plane saying this server is no longer the
// shop's (it was set up on another computer, or removed): it locks until
// activated again.
func (m *Manager) Disconnected(ctx context.Context) {
	if _, err := m.pool.Exec(ctx, `DELETE FROM license WHERE id = 1`); err != nil {
		slog.Warn("forget license", "err", err)
	}
	m.AwaitActivation()
}

// key is the key entitlements are verified with, or nil.
func (m *Manager) key() ed25519.PublicKey {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.pub
}

// Load reads the stored entitlement. A stored one that no longer verifies
// (edited, or signed by another key) is ignored.
func (m *Manager) Load(ctx context.Context) error {
	pub := m.key()
	if pub == nil {
		return nil
	}
	var s license.Signed
	var maxSeen time.Time
	err := m.pool.QueryRow(ctx, `SELECT payload, signature, max_seen_at FROM license WHERE id = 1`).
		Scan(&s.Payload, &s.Signature, &maxSeen)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.maxSeen, m.saved = maxSeen, maxSeen
	e, err := s.Verify(pub)
	if err != nil {
		slog.Warn("stored entitlement rejected; running on Basic until the control plane sends a new one", "err", err)
		return nil
	}
	m.current, m.verified = e, true
	return nil
}

// Save verifies and stores an entitlement from the control plane.
func (m *Manager) Save(ctx context.Context, s license.Signed) error {
	pub := m.key()
	if pub == nil {
		return nil
	}
	e, err := s.Verify(pub)
	if err != nil {
		return err
	}
	clock := m.clock()
	if _, err := m.pool.Exec(ctx, `
		INSERT INTO license (id, payload, signature, received_at, max_seen_at) VALUES (1, $1, $2, now(), $3)
		ON CONFLICT (id) DO UPDATE SET payload = EXCLUDED.payload, signature = EXCLUDED.signature,
		       received_at = now(), max_seen_at = GREATEST(license.max_seen_at, EXCLUDED.max_seen_at)`,
		s.Payload, s.Signature, clock); err != nil {
		return err
	}
	m.mu.Lock()
	changed := m.current.Plan != e.Plan || m.current.Suspended != e.Suspended || m.current.PaidUntil != e.PaidUntil
	m.current, m.verified, m.saved = e, true, clock
	m.mu.Unlock()
	if changed {
		slog.Info("entitlement updated", "plan", e.Plan, "paid_until", e.PaidUntil, "suspended", e.Suspended)
	}
	return nil
}

// clock is the time billing is judged by: never earlier than a time this
// server has already seen, nor than the entitlement's own issue time.
func (m *Manager) clock() time.Time {
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()
	if now.After(m.maxSeen) {
		m.maxSeen = now
	}
	if m.current.IssuedAt.After(m.maxSeen) {
		m.maxSeen = m.current.IssuedAt
	}
	return m.maxSeen
}

// Persist writes the clock's high-water mark, at most every few minutes.
func (m *Manager) Persist(ctx context.Context) {
	if m.key() == nil {
		return
	}
	clock := m.clock()
	m.mu.RLock()
	due := clock.Sub(m.saved) > 5*time.Minute
	m.mu.RUnlock()
	if !due {
		return
	}
	if _, err := m.pool.Exec(ctx, `UPDATE license SET max_seen_at = GREATEST(max_seen_at, $1) WHERE id = 1`, clock); err != nil {
		slog.Warn("save license clock", "err", err)
		return
	}
	m.mu.Lock()
	m.saved = clock
	m.mu.Unlock()
}

// State is the entitlement evaluated now.
func (m *Manager) State() license.State {
	clock := m.clock()
	m.mu.RLock()
	e, verified, awaiting := m.current, m.verified, m.awaiting
	m.mu.RUnlock()
	s := e.Evaluate(clock, m.loc)
	s.Verified = verified
	if awaiting {
		s.Billing, s.Locked, s.Managed, s.DaysLeft, s.LocksOn = license.BillingNotActivated, true, true, nil, ""
	}
	return s
}
