package control

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"github.com/kentezra21/inventory-system/backend/internal/license"
)

// Subscription is a shop's plan and billing as the developer set them.
type Subscription struct {
	Plan license.Plan `json:"plan"`
	// Overrides of the plan's defaults; features not listed follow the plan.
	Overrides map[license.Feature]bool `json:"overrides"`
	// MaxDevices overrides the plan's scanning-device limit; null follows the plan.
	MaxDevices *int    `json:"max_devices"`
	PaidUntil  *string `json:"paid_until"` // YYYY-MM-DD; null: billing not enforced
	GraceDays  int     `json:"grace_days"`
	Suspended  bool    `json:"suspended"`
	Note       string  `json:"note"`
}

// Validate checks a subscription the developer submitted.
func (s *Subscription) Validate() error {
	if !s.Plan.Valid() {
		return errors.New(`plan must be "basic" or "pro"`)
	}
	known := map[license.Feature]bool{}
	for _, f := range license.Catalog {
		known[f.Key] = true
	}
	for f := range s.Overrides {
		if !known[f] {
			return fmt.Errorf("unknown feature %q", f)
		}
	}
	if s.MaxDevices != nil && (*s.MaxDevices < 0 || *s.MaxDevices > 100) {
		return errors.New("max_devices must be between 0 and 100")
	}
	if s.PaidUntil != nil {
		if _, err := time.Parse("2006-01-02", *s.PaidUntil); err != nil {
			return errors.New("paid_until must be a date (YYYY-MM-DD)")
		}
	}
	if s.GraceDays < 0 || s.GraceDays > 60 {
		return errors.New("grace_days must be between 0 and 60")
	}
	if len(s.Note) > 500 {
		return errors.New("note is too long")
	}
	if s.Overrides == nil {
		s.Overrides = map[license.Feature]bool{}
	}
	return nil
}

// Entitlement is what the shop runs under: the plan's defaults with the
// developer's overrides applied.
func (s Subscription) Entitlement(id uuid.UUID, shop, support string, now time.Time) license.Entitlement {
	features, devices := license.Defaults(s.Plan)
	for f, on := range s.Overrides {
		features[f] = on
	}
	if s.MaxDevices != nil {
		devices = *s.MaxDevices
	}
	e := license.Entitlement{
		Version: 1, InstallationID: id.String(), ShopName: shop, Plan: s.Plan, Features: features,
		MaxCaptureDevices: devices, GraceDays: s.GraceDays, Suspended: s.Suspended, Support: support,
		IssuedAt: now.UTC().Truncate(time.Second),
	}
	if s.PaidUntil != nil {
		e.PaidUntil = *s.PaidUntil
	}
	return e
}

func (s *Store) Subscription(ctx context.Context, id uuid.UUID) (Subscription, string, error) {
	var sub Subscription
	var name string
	var overrides []byte
	var paid *time.Time
	err := s.pool.QueryRow(ctx, `
		SELECT name, plan, features, max_devices, paid_until, grace_days, suspended, billing_note
		FROM installations WHERE id = $1`, id).
		Scan(&name, &sub.Plan, &overrides, &sub.MaxDevices, &paid, &sub.GraceDays, &sub.Suspended, &sub.Note)
	if errors.Is(err, pgx.ErrNoRows) {
		return sub, "", ErrNotFound
	}
	if err != nil {
		return sub, "", err
	}
	sub.Overrides = map[license.Feature]bool{}
	_ = json.Unmarshal(overrides, &sub.Overrides)
	if paid != nil {
		d := paid.Format("2006-01-02")
		sub.PaidUntil = &d
	}
	return sub, name, nil
}

func (s *Store) SetSubscription(ctx context.Context, id uuid.UUID, sub Subscription) error {
	overrides, err := json.Marshal(sub.Overrides)
	if err != nil {
		return err
	}
	return affected(s.pool.Exec(ctx, `
		UPDATE installations SET plan = $2, features = $3, max_devices = $4, paid_until = $5::date,
		       grace_days = $6, suspended = $7, billing_note = $8
		WHERE id = $1`, id, sub.Plan, overrides, sub.MaxDevices, sub.PaidUntil, sub.GraceDays, sub.Suspended, sub.Note))
}

// RecordPayment extends the paid period by `months` from the later of the
// current paid-until date and today, and logs the payment.
func (s *Store) RecordPayment(ctx context.Context, id uuid.UUID, months int, note string, today time.Time) (string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit
	var paid *time.Time
	err = tx.QueryRow(ctx, `SELECT paid_until FROM installations WHERE id = $1 FOR UPDATE`, id).Scan(&paid)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNotFound
	}
	if err != nil {
		return "", err
	}
	// Paying after the due date restarts the month from today: the shop
	// doesn't owe for days it was locked.
	from := time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC).AddDate(0, 0, -1)
	if paid != nil && paid.After(from) {
		from = *paid
	}
	until := from.AddDate(0, months, 0).Format("2006-01-02")
	if _, err := tx.Exec(ctx, `UPDATE installations SET paid_until = $2::date, suspended = false WHERE id = $1`, id, until); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `INSERT INTO payments (installation_id, months, paid_until, note) VALUES ($1, $2, $3::date, $4)`,
		id, months, until, note); err != nil {
		return "", err
	}
	return until, tx.Commit(ctx)
}

type Payment struct {
	ID        int64     `json:"id"`
	Months    int       `json:"months"`
	PaidUntil string    `json:"paid_until"`
	Note      string    `json:"note"`
	CreatedAt time.Time `json:"created_at"`
}

func (s *Store) Payments(ctx context.Context, id uuid.UUID, limit int) ([]Payment, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, months, to_char(paid_until, 'YYYY-MM-DD'), note, created_at FROM payments
		WHERE installation_id = $1 ORDER BY created_at DESC LIMIT $2`, id, limit)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Payment, error) {
		var p Payment
		return p, row.Scan(&p.ID, &p.Months, &p.PaidUntil, &p.Note, &p.CreatedAt)
	})
	if items == nil {
		items = []Payment{}
	}
	return items, err
}

// SigningKey returns the entitlement signing key, creating it on first use.
func (s *Store) SigningKey(ctx context.Context) (ed25519.PrivateKey, error) {
	var priv []byte
	err := s.pool.QueryRow(ctx, `SELECT private_key FROM signing_keys WHERE id = 1`).Scan(&priv)
	if errors.Is(err, pgx.ErrNoRows) {
		pub, key, err := ed25519.GenerateKey(nil)
		if err != nil {
			return nil, err
		}
		if _, err := s.pool.Exec(ctx,
			`INSERT INTO signing_keys (id, private_key, public_key) VALUES (1, $1, $2) ON CONFLICT (id) DO NOTHING`,
			[]byte(key), []byte(pub)); err != nil {
			return nil, err
		}
		// Another replica may have won the race; read whichever key is stored.
		return s.SigningKey(ctx)
	}
	if err != nil {
		return nil, err
	}
	if len(priv) != ed25519.PrivateKeySize {
		return nil, errors.New("stored signing key is corrupt")
	}
	return ed25519.PrivateKey(priv), nil
}

// PublicKey is the base64 key shops verify entitlements with.
func PublicKey(key ed25519.PrivateKey) string {
	return base64.StdEncoding.EncodeToString(key.Public().(ed25519.PublicKey))
}

// SaveShopReport stores what the shop said about its devices and billing.
func (s *Store) SaveShopReport(ctx context.Context, id uuid.UUID, devices int, billing string) error {
	_, err := s.pool.Exec(ctx, `UPDATE installations SET devices_in_use = $2, shop_billing = $3 WHERE id = $1`, id, devices, billing)
	return err
}
