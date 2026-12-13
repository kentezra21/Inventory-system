// Package telemetry records how the apps are used and what goes wrong in
// them, and reports both to the developer's control plane.
package telemetry

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// App is which client app a report came from.
type App string

const (
	AppPOS       App = "pos"
	AppInventory App = "inventory"
)

func (a App) Valid() bool { return a == AppPOS || a == AppInventory }

// Kind is what sort of problem an event describes.
type Kind string

const (
	KindNetwork   Kind = "network_error"
	KindException Kind = "exception"
	// KindReport is an issue a person typed in the app.
	KindReport Kind = "user_report"
)

func (k Kind) Valid() bool { return k == KindNetwork || k == KindException || k == KindReport }

// Event is one problem an app hit, possibly several times.
type Event struct {
	ID         int64     `json:"id"` // the shop's row id; the control plane dedupes on it
	App        App       `json:"app"`
	Kind       Kind      `json:"kind"`
	Message    string    `json:"message"`
	Count      int       `json:"count"`
	Platform   string    `json:"platform"`
	AppVersion string    `json:"app_version"`
	FirstAt    time.Time `json:"first_at"`
	LastAt     time.Time `json:"last_at"`
}

type Store struct{ pool *pgxpool.Pool }

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

// Ping marks a user as active in an app today.
func (s *Store) Ping(ctx context.Context, user uuid.UUID, app App, now time.Time) error {
	_, err := s.pool.Exec(ctx, `
		INSERT INTO app_activity (user_id, app, day, first_seen, last_seen)
		VALUES ($1, $2, ($3::timestamptz AT TIME ZONE 'UTC')::date, $3, $3)
		ON CONFLICT (user_id, app, day) DO UPDATE
		SET last_seen = GREATEST(app_activity.last_seen, EXCLUDED.last_seen), pings = app_activity.pings + 1`,
		user, app, now)
	return err
}

// Record stores problems reported by an app.
func (s *Store) Record(ctx context.Context, user uuid.UUID, events []Event) error {
	if len(events) == 0 {
		return nil
	}
	batch := &pgx.Batch{}
	for _, e := range events {
		batch.Queue(`
			INSERT INTO telemetry_events (app, kind, message, count, user_id, platform, app_version, first_at, last_at)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
			e.App, e.Kind, e.Message, e.Count, user, e.Platform, e.AppVersion, e.FirstAt, e.LastAt)
	}
	return s.pool.SendBatch(ctx, batch).Close()
}

// Usage is how many people used each app, as of a heartbeat.
type Usage struct {
	// Active in the last 15 minutes.
	ActivePOS       int `json:"active_pos"`
	ActiveInventory int `json:"active_inventory"`
	// Used the app today (UTC).
	TodayPOS       int `json:"today_pos"`
	TodayInventory int `json:"today_inventory"`
	// Pings today across both apps: roughly, minutes of use / 5.
	PingsToday int `json:"pings_today"`
	// Accounts that can sign in, by app they'd use.
	UsersPOS       int `json:"users_pos"`
	UsersInventory int `json:"users_inventory"`
	SalesToday     int `json:"sales_today"`
}

func (s *Store) Usage(ctx context.Context, now time.Time) (Usage, error) {
	var u Usage
	err := s.pool.QueryRow(ctx, `
		WITH today AS (SELECT ($1::timestamptz AT TIME ZONE 'UTC')::date AS d)
		SELECT
		  count(DISTINCT a.user_id) FILTER (WHERE a.app = 'pos' AND a.last_seen > $1::timestamptz - interval '15 minutes'),
		  count(DISTINCT a.user_id) FILTER (WHERE a.app = 'inventory' AND a.last_seen > $1::timestamptz - interval '15 minutes'),
		  count(DISTINCT a.user_id) FILTER (WHERE a.app = 'pos'),
		  count(DISTINCT a.user_id) FILTER (WHERE a.app = 'inventory'),
		  COALESCE(sum(a.pings), 0)::int,
		  (SELECT count(*) FROM users WHERE active AND role IN ('owner', 'admin', 'manager', 'cashier')),
		  (SELECT count(*) FROM users WHERE active AND role IN ('owner', 'admin', 'manager', 'stock_clerk')),
		  (SELECT count(*) FROM sales s, today WHERE s.status = 'completed'
		     AND (s.created_at AT TIME ZONE 'UTC')::date = today.d)
		FROM today LEFT JOIN app_activity a ON a.day = today.d`, now).
		Scan(&u.ActivePOS, &u.ActiveInventory, &u.TodayPOS, &u.TodayInventory, &u.PingsToday,
			&u.UsersPOS, &u.UsersInventory, &u.SalesToday)
	return u, err
}

// Unshipped returns up to limit events the control plane hasn't received.
func (s *Store) Unshipped(ctx context.Context, limit int) ([]Event, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT id, app, kind, message, count, platform, app_version, first_at, last_at
		FROM telemetry_events WHERE shipped_at IS NULL ORDER BY id LIMIT $1`, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (Event, error) {
		var e Event
		return e, row.Scan(&e.ID, &e.App, &e.Kind, &e.Message, &e.Count, &e.Platform, &e.AppVersion, &e.FirstAt, &e.LastAt)
	})
}

// MarkShipped records that the control plane has events up to and including id.
func (s *Store) MarkShipped(ctx context.Context, ids []int64, now time.Time) error {
	if len(ids) == 0 {
		return nil
	}
	_, err := s.pool.Exec(ctx, `UPDATE telemetry_events SET shipped_at = $2 WHERE id = ANY($1)`, ids, now)
	return err
}

// Prune drops shipped events and activity older than the retention period.
func (s *Store) Prune(ctx context.Context, before time.Time) error {
	if _, err := s.pool.Exec(ctx, `DELETE FROM telemetry_events WHERE shipped_at IS NOT NULL AND shipped_at < $1`, before); err != nil {
		return err
	}
	_, err := s.pool.Exec(ctx, `DELETE FROM app_activity WHERE day < ($1::timestamptz AT TIME ZONE 'UTC')::date`, before)
	return err
}
