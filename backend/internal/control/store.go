// Package control is the developer's control plane: it receives heartbeats
// from every shop's API, tracks uptime and outages, collects the apps' error
// reports, and alerts the developer when a shop goes down.
package control

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/kentezra21/inventory-system/backend/internal/license"
	"github.com/kentezra21/inventory-system/backend/internal/telemetry"
)

var (
	ErrNotFound     = errors.New("not found")
	ErrUnknownToken = errors.New("unknown installation token")
)

type Status string

const (
	StatusPending Status = "pending"
	StatusUp      Status = "up"
	StatusDown    Status = "down"
)

// Installation is one shop's server as the developer sees it.
type Installation struct {
	ID           uuid.UUID       `json:"id"`
	Name         string          `json:"name"`
	Contact      string          `json:"contact"`
	Business     *BusinessRef    `json:"business"` // the owner's other shops share it
	Status       Status          `json:"status"`
	StatusSince  time.Time       `json:"status_since"`
	FirstSeenAt  *time.Time      `json:"first_seen_at"`
	LastSeenAt   *time.Time      `json:"last_seen_at"`
	Version      string          `json:"version"`
	StartedAt    *time.Time      `json:"started_at"`
	DBOK         *bool           `json:"db_ok"`
	DBLatencyMS  *float64        `json:"db_latency_ms"`
	Usage        telemetry.Usage `json:"usage"`
	CreatedAt    time.Time       `json:"created_at"`
	Uptime24h    *float64        `json:"uptime_24h"` // 0..1, null before the first heartbeat
	Uptime30d    *float64        `json:"uptime_30d"`
	Errors24h    int             `json:"errors_24h"`
	OpenIncident *Incident       `json:"open_incident"`

	// Set up with a sign-up code (or connected by hand before codes existed).
	ActivatedAt   *time.Time  `json:"activated_at"`
	ActivatedFrom string      `json:"activated_from"`
	SignupCode    *SignupCode `json:"signup_code"` // the latest one
	// Set when two servers seem to be using this shop's licence.
	CloneSuspectedAt *time.Time `json:"clone_suspected_at"`

	Subscription Subscription  `json:"subscription"`
	License      license.State `json:"license"` // the effective entitlement, evaluated now
	DevicesInUse int           `json:"devices_in_use"`
	ShopBilling  string        `json:"shop_billing"` // as the shop last reported it
	// RemoteURL is where the shop's apps open away from its Wi-Fi; only on
	// a single shop's page.
	RemoteURL string `json:"remote_url,omitempty"`
}

type Incident struct {
	ID               int64      `json:"id"`
	InstallationID   uuid.UUID  `json:"installation_id"`
	InstallationName string     `json:"installation_name"`
	Reason           string     `json:"reason"`
	StartedAt        time.Time  `json:"started_at"`
	EndedAt          *time.Time `json:"ended_at"`
	DurationSec      float64    `json:"duration_seconds"` // so far, while open
}

// Transition is a change of an installation's status, worth an alert.
type Transition struct {
	ID     uuid.UUID
	Name   string
	From   Status
	To     Status
	Reason string    // why it went down
	Since  time.Time // when the new status began
	Down   time.Duration
}

type Store struct {
	pool *pgxpool.Pool
	// loc is the developer's time zone: billing days are counted in it.
	loc *time.Location
}

func NewStore(pool *pgxpool.Pool) *Store { return &Store{pool: pool, loc: time.UTC} }

// WithLocation sets the time zone billing days are counted in.
func (s *Store) WithLocation(loc *time.Location) *Store {
	s.loc = loc
	return s
}

// uptime is SQL for the share of [from, now] that installation `i` was up,
// counted from its first heartbeat; null before that. %[1]s is the from
// parameter and %[2]s the now parameter.
const uptime = `(CASE WHEN i.first_seen_at IS NULL OR GREATEST(%[1]s, i.first_seen_at) >= %[2]s THEN NULL ELSE
	GREATEST(0, 1 - (SELECT COALESCE(sum(EXTRACT(EPOCH FROM
	        LEAST(COALESCE(x.ended_at, %[2]s), %[2]s) - GREATEST(x.started_at, %[1]s, i.first_seen_at))), 0)
	     FROM incidents x
	     WHERE x.installation_id = i.id AND x.started_at < %[2]s
	       AND COALESCE(x.ended_at, %[2]s) > GREATEST(%[1]s, i.first_seen_at))
	  / EXTRACT(EPOCH FROM %[2]s - GREATEST(%[1]s, i.first_seen_at)))::float8 END)`

func uptimeSQL(from, now string) string { return fmt.Sprintf(uptime, from, now) }

// Developers ---------------------------------------------------------------

type Developer struct {
	ID           uuid.UUID `json:"id"`
	Email        string    `json:"email"`
	Name         string    `json:"name"`
	PasswordHash string    `json:"-"`
}

func (s *Store) DeveloperByEmail(ctx context.Context, email string) (Developer, error) {
	return s.developer(ctx, `lower(email) = lower($1)`, email)
}

func (s *Store) DeveloperByID(ctx context.Context, id uuid.UUID) (Developer, error) {
	return s.developer(ctx, `id = $1`, id)
}

func (s *Store) developer(ctx context.Context, where string, arg any) (Developer, error) {
	var d Developer
	err := s.pool.QueryRow(ctx, `SELECT id, email, name, password_hash FROM developers WHERE `+where, arg).
		Scan(&d.ID, &d.Email, &d.Name, &d.PasswordHash)
	if errors.Is(err, pgx.ErrNoRows) {
		return d, ErrNotFound
	}
	return d, err
}

func (s *Store) CountDevelopers(ctx context.Context) (int, error) {
	var n int
	return n, s.pool.QueryRow(ctx, `SELECT count(*) FROM developers`).Scan(&n)
}

func (s *Store) CreateDeveloper(ctx context.Context, email, name, hash string) error {
	_, err := s.pool.Exec(ctx, `INSERT INTO developers (email, name, password_hash) VALUES ($1, $2, $3)`, email, name, hash)
	return err
}

// Installations ------------------------------------------------------------

const selectInstallation = `
	SELECT i.id, i.name, i.contact, i.status, i.status_since, i.first_seen_at, i.last_seen_at, i.version,
	       i.started_at, i.db_ok, i.db_latency_ms, i.usage, i.created_at,
	       %s, %s,
	       COALESCE((SELECT sum(e.count) FROM client_errors e
	                 WHERE e.installation_id = i.id AND e.last_at > $1::timestamptz - interval '24 hours'), 0)::int,
	       o.id, o.reason, o.started_at,
	       i.plan, i.features, i.max_devices, to_char(i.paid_until, 'YYYY-MM-DD'), i.grace_days, i.suspended,
	       i.billing_note, i.devices_in_use, i.shop_billing,
	       i.activated_at, i.activated_from, i.clone_suspected_at,
	       c.hint, c.created_at, c.expires_at, c.used_at,
	       b.id, b.name
	FROM installations i
	LEFT JOIN businesses b ON b.id = i.business_id
	LEFT JOIN LATERAL (SELECT hint, created_at, expires_at, used_at FROM signup_codes
	                   WHERE installation_id = i.id ORDER BY created_at DESC LIMIT 1) c ON true
	LEFT JOIN incidents o ON o.installation_id = i.id AND o.ended_at IS NULL`

func installationQuery() string {
	return fmt.Sprintf(selectInstallation,
		uptimeSQL(`($1::timestamptz - interval '24 hours')`, `$1::timestamptz`),
		uptimeSQL(`($1::timestamptz - interval '30 days')`, `$1::timestamptz`))
}

func (s *Store) scanInstallation(row pgx.Row, now time.Time) (Installation, error) {
	var i Installation
	var usage, overrides []byte
	sub := &i.Subscription
	var openID *int64
	var openReason *string
	var openStart *time.Time
	var codeHint *string
	var codeCreated, codeExpires, codeUsed *time.Time
	var businessID *uuid.UUID
	var businessName *string
	err := row.Scan(&i.ID, &i.Name, &i.Contact, &i.Status, &i.StatusSince, &i.FirstSeenAt, &i.LastSeenAt, &i.Version,
		&i.StartedAt, &i.DBOK, &i.DBLatencyMS, &usage, &i.CreatedAt, &i.Uptime24h, &i.Uptime30d, &i.Errors24h,
		&openID, &openReason, &openStart,
		&sub.Plan, &overrides, &sub.MaxDevices, &sub.PaidUntil, &sub.GraceDays, &sub.Suspended, &sub.Note,
		&i.DevicesInUse, &i.ShopBilling,
		&i.ActivatedAt, &i.ActivatedFrom, &i.CloneSuspectedAt,
		&codeHint, &codeCreated, &codeExpires, &codeUsed,
		&businessID, &businessName)
	if err != nil {
		return i, err
	}
	if businessID != nil {
		i.Business = &BusinessRef{ID: *businessID, Name: *businessName}
	}
	if codeHint != nil {
		i.SignupCode = &SignupCode{Hint: *codeHint, CreatedAt: *codeCreated, ExpiresAt: *codeExpires, UsedAt: codeUsed}
	}
	sub.Overrides = map[license.Feature]bool{}
	_ = json.Unmarshal(overrides, &sub.Overrides)
	i.License = sub.Entitlement(i.ID, i.Name, "", now).Evaluate(now, s.loc)
	i.License.Verified = true
	if len(usage) > 0 {
		_ = json.Unmarshal(usage, &i.Usage)
	}
	if openID != nil {
		i.OpenIncident = &Incident{
			ID: *openID, InstallationID: i.ID, InstallationName: i.Name, Reason: *openReason, StartedAt: *openStart,
			DurationSec: now.Sub(*openStart).Seconds(),
		}
	}
	return i, nil
}

// Installations lists every installation: down first, then by name.
func (s *Store) Installations(ctx context.Context, now time.Time) ([]Installation, error) {
	rows, err := s.pool.Query(ctx, installationQuery()+`
		ORDER BY CASE i.status WHEN 'down' THEN 0 WHEN 'pending' THEN 2 ELSE 1 END, lower(i.name)`, now)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Installation, error) { return s.scanInstallation(row, now) })
	if items == nil {
		items = []Installation{}
	}
	return items, err
}

func (s *Store) Installation(ctx context.Context, id uuid.UUID, now time.Time) (Installation, error) {
	i, err := s.scanInstallation(s.pool.QueryRow(ctx, installationQuery()+` WHERE i.id = $2`, now, id), now)
	if errors.Is(err, pgx.ErrNoRows) {
		return i, ErrNotFound
	}
	return i, err
}

func (s *Store) CreateInstallation(ctx context.Context, name, contact, tokenHash string) (uuid.UUID, error) {
	var id uuid.UUID
	err := s.pool.QueryRow(ctx,
		`INSERT INTO installations (name, contact, token_hash) VALUES ($1, $2, $3) RETURNING id`,
		name, contact, tokenHash).Scan(&id)
	return id, err
}

func (s *Store) UpdateInstallation(ctx context.Context, id uuid.UUID, name, contact string) error {
	return affected(s.pool.Exec(ctx, `UPDATE installations SET name = $2, contact = $3 WHERE id = $1`, id, name, contact))
}

func (s *Store) RotateToken(ctx context.Context, id uuid.UUID, tokenHash string) error {
	return affected(s.pool.Exec(ctx, `UPDATE installations SET token_hash = $2, activated_at = COALESCE(activated_at, now()), started_at = NULL, overlap_since = NULL, overlap_strikes = 0, clone_suspected_at = NULL WHERE id = $1`, id, tokenHash))
}

func (s *Store) DeleteInstallation(ctx context.Context, id uuid.UUID) error {
	return affected(s.pool.Exec(ctx, `DELETE FROM installations WHERE id = $1`, id))
}

func affected(tag interface{ RowsAffected() int64 }, err error) error {
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

// Heartbeats and outages ---------------------------------------------------

// RecordHeartbeat stores a heartbeat from the installation holding tokenHash.
// It returns the installation and, when its status changed, the transition.
//
// clone is true the moment the installation starts to look like it's running
// on two servers at once: heartbeats keep arriving from a server process
// older than the newest one seen.
func (s *Store) RecordHeartbeat(ctx context.Context, tokenHash string, hb telemetry.Heartbeat, now time.Time) (id uuid.UUID, t *Transition, clone bool, err error) {
	id, t, clone, err = s.recordHeartbeat(ctx, tokenHash, hb, now)
	return
}

func (s *Store) recordHeartbeat(ctx context.Context, tokenHash string, hb telemetry.Heartbeat, now time.Time) (uuid.UUID, *Transition, bool, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return uuid.Nil, nil, false, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit

	var id uuid.UUID
	var name string
	var from Status
	var since time.Time
	var newest, overlapSince, suspected *time.Time
	var strikes int
	err = tx.QueryRow(ctx, `
		SELECT id, name, status, status_since, started_at, overlap_since, overlap_strikes, clone_suspected_at
		FROM installations WHERE token_hash = $1 FOR UPDATE`, tokenHash).
		Scan(&id, &name, &from, &since, &newest, &overlapSince, &strikes, &suspected)
	if errors.Is(err, pgx.ErrNoRows) {
		return uuid.Nil, nil, false, ErrUnknownToken
	}
	if err != nil {
		return uuid.Nil, nil, false, err
	}

	to := StatusUp
	if !hb.DBOK {
		to = StatusDown
	}
	usage, err := json.Marshal(hb.Usage)
	if err != nil {
		return uuid.Nil, nil, false, err
	}
	var started *time.Time
	if !hb.StartedAt.IsZero() {
		started = &hb.StartedAt
	}
	// A process that started before the newest one seen is still running:
	// two servers share this token (or one is restarting).
	clone := false
	if started != nil && newest != nil && started.Before(newest.Add(-2*time.Second)) {
		if overlapSince == nil || now.Sub(*overlapSince) > time.Hour {
			overlapSince, strikes = &now, 0
		}
		strikes++
		if strikes >= overlapStrikes && suspected == nil {
			suspected, clone = &now, true
		}
	}
	if newest != nil && (started == nil || started.Before(*newest)) {
		started = newest // show the newest process's start
	}
	if _, err := tx.Exec(ctx, `
		UPDATE installations
		SET last_seen_at = $2, first_seen_at = COALESCE(first_seen_at, $2), version = $3, started_at = $4,
		    db_ok = $5, db_latency_ms = $6, usage = $7, status = $8,
		    status_since = CASE WHEN status <> $8 THEN $2 ELSE status_since END,
		    overlap_since = $9, overlap_strikes = $10, clone_suspected_at = $11
		WHERE id = $1`,
		id, now, hb.Version, started, hb.DBOK, hb.DBLatency, usage, to, overlapSince, strikes, suspected); err != nil {
		return uuid.Nil, nil, false, err
	}

	var t *Transition
	if from != to {
		t = &Transition{ID: id, Name: name, From: from, To: to, Since: now}
		switch to {
		case StatusDown:
			t.Reason = "database_down"
			if err := openIncident(ctx, tx, id, t.Reason, now); err != nil {
				return uuid.Nil, nil, false, err
			}
		case StatusUp:
			var start time.Time
			err := tx.QueryRow(ctx, `
				UPDATE incidents SET ended_at = $2 WHERE installation_id = $1 AND ended_at IS NULL
				RETURNING started_at`, id, now).Scan(&start)
			if err == nil {
				t.Down = now.Sub(start)
			} else if !errors.Is(err, pgx.ErrNoRows) {
				return uuid.Nil, nil, false, err
			}
		}
	}

	u := hb.Usage
	if _, err := tx.Exec(ctx, `
		INSERT INTO usage_hourly (installation_id, hour, peak_pos, peak_inventory, today_pos, today_inventory,
		                          pings_today, sales_today, heartbeats)
		VALUES ($1, date_trunc('hour', $2::timestamptz), $3, $4, $5, $6, $7, $8, 1)
		ON CONFLICT (installation_id, hour) DO UPDATE SET
		  peak_pos = GREATEST(usage_hourly.peak_pos, EXCLUDED.peak_pos),
		  peak_inventory = GREATEST(usage_hourly.peak_inventory, EXCLUDED.peak_inventory),
		  today_pos = EXCLUDED.today_pos, today_inventory = EXCLUDED.today_inventory,
		  pings_today = EXCLUDED.pings_today, sales_today = EXCLUDED.sales_today,
		  heartbeats = usage_hourly.heartbeats + 1`,
		id, now, u.ActivePOS, u.ActiveInventory, u.TodayPOS, u.TodayInventory, u.PingsToday, u.SalesToday); err != nil {
		return uuid.Nil, nil, false, err
	}

	if len(hb.Events) > 0 {
		batch := &pgx.Batch{}
		for _, e := range hb.Events {
			batch.Queue(`
				INSERT INTO client_errors (installation_id, client_event_id, app, kind, message, count, platform,
				                           app_version, first_at, last_at)
				VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
				ON CONFLICT (installation_id, client_event_id) DO NOTHING`,
				id, e.ID, e.App, e.Kind, e.Message, max(e.Count, 1), e.Platform, e.AppVersion, e.FirstAt, e.LastAt)
		}
		if err := tx.SendBatch(ctx, batch).Close(); err != nil {
			return uuid.Nil, nil, false, err
		}
	}
	return id, t, clone, tx.Commit(ctx)
}

func openIncident(ctx context.Context, tx pgx.Tx, id uuid.UUID, reason string, at time.Time) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO incidents (installation_id, reason, started_at)
		SELECT $1, $2, $3 WHERE NOT EXISTS (SELECT 1 FROM incidents WHERE installation_id = $1 AND ended_at IS NULL)`,
		id, reason, at)
	return err
}

// MarkSilent marks installations that were up but haven't sent a heartbeat
// since cutoff as down. The outage starts at their last heartbeat.
func (s *Store) MarkSilent(ctx context.Context, cutoff time.Time) ([]Transition, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck // no-op after commit

	rows, err := tx.Query(ctx, `
		UPDATE installations SET status = 'down', status_since = last_seen_at
		WHERE status = 'up' AND last_seen_at < $1
		RETURNING id, name, last_seen_at`, cutoff)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Transition, error) {
		t := Transition{From: StatusUp, To: StatusDown, Reason: "no_heartbeat"}
		return t, row.Scan(&t.ID, &t.Name, &t.Since)
	})
	if err != nil {
		return nil, err
	}
	for _, t := range out {
		if err := openIncident(ctx, tx, t.ID, t.Reason, t.Since); err != nil {
			return nil, err
		}
	}
	return out, tx.Commit(ctx)
}

// Overview -----------------------------------------------------------------

type Overview struct {
	Installations struct {
		Total   int `json:"total"`
		Up      int `json:"up"`
		Down    int `json:"down"`
		Pending int `json:"pending"`
	} `json:"installations"`
	Users struct {
		ActivePOS       int `json:"active_pos"`
		ActiveInventory int `json:"active_inventory"`
		TodayPOS        int `json:"today_pos"`
		TodayInventory  int `json:"today_inventory"`
		AccountsPOS     int `json:"accounts_pos"`
		AccountsInv     int `json:"accounts_inventory"`
		SalesToday      int `json:"sales_today"`
	} `json:"users"`
	Errors24h struct {
		Network   int `json:"network"`
		Exception int `json:"exception"`
	} `json:"errors_24h"`
	Billing struct {
		Pro    int `json:"pro"`
		Basic  int `json:"basic"`
		Grace  int `json:"grace"`
		Locked int `json:"locked"` // locked or suspended
	} `json:"billing"`
	Uptime30d *float64     `json:"uptime_30d"` // average over installations that have reported
	Daily     []DayUsage   `json:"daily"`      // all installations together
	Open      []Incident   `json:"open_incidents"`
	Recent    []Incident   `json:"recent_incidents"`
	TopErrors []ErrorGroup `json:"top_errors"`
}

func (s *Store) Overview(ctx context.Context, now time.Time, offsetMinutes int) (Overview, error) {
	var o Overview
	list, err := s.Installations(ctx, now)
	if err != nil {
		return o, err
	}
	var upSum float64
	var upN int
	for _, i := range list {
		o.Installations.Total++
		switch i.Status {
		case StatusUp:
			o.Installations.Up++
		case StatusDown:
			o.Installations.Down++
		default:
			o.Installations.Pending++
		}
		u := i.Usage
		o.Users.ActivePOS += u.ActivePOS
		o.Users.ActiveInventory += u.ActiveInventory
		o.Users.TodayPOS += u.TodayPOS
		o.Users.TodayInventory += u.TodayInventory
		o.Users.AccountsPOS += u.UsersPOS
		o.Users.AccountsInv += u.UsersInventory
		o.Users.SalesToday += u.SalesToday
		if i.Uptime30d != nil {
			upSum += *i.Uptime30d
			upN++
		}
		if i.OpenIncident != nil {
			o.Open = append(o.Open, *i.OpenIncident)
		}
		if i.Subscription.Plan == license.PlanPro {
			o.Billing.Pro++
		} else {
			o.Billing.Basic++
		}
		switch {
		case i.License.Locked:
			o.Billing.Locked++
		case i.License.Billing == license.BillingGrace:
			o.Billing.Grace++
		}
	}
	if upN > 0 {
		avg := upSum / float64(upN)
		o.Uptime30d = &avg
	}
	if o.Open == nil {
		o.Open = []Incident{}
	}
	if err := s.pool.QueryRow(ctx, `
		SELECT COALESCE(sum(count) FILTER (WHERE kind = 'network_error'), 0)::int,
		       COALESCE(sum(count) FILTER (WHERE kind = 'exception'), 0)::int
		FROM client_errors WHERE last_at > $1::timestamptz - interval '24 hours'`, now).
		Scan(&o.Errors24h.Network, &o.Errors24h.Exception); err != nil {
		return o, err
	}
	if o.Daily, err = s.DailyUsage(ctx, nil, 14, offsetMinutes, now); err != nil {
		return o, err
	}
	if o.Recent, err = s.Incidents(ctx, nil, 8, now); err != nil {
		return o, err
	}
	if o.TopErrors, err = s.ErrorGroups(ctx, ErrorFilter{Days: 7, Limit: 5}, now); err != nil {
		return o, err
	}
	return o, nil
}

// DayUsage is one day's usage and uptime, for one installation or all.
type DayUsage struct {
	Date           string   `json:"date"`
	PeakPOS        int      `json:"peak_pos"`
	PeakInventory  int      `json:"peak_inventory"`
	UsersPOS       int      `json:"users_pos"` // distinct users that day
	UsersInventory int      `json:"users_inventory"`
	Pings          int      `json:"pings"`
	Sales          int      `json:"sales"`
	Uptime         *float64 `json:"uptime"` // null for days before the first heartbeat (one installation only)
}

// DailyUsage returns `days` days ending today on the developer's clock.
// Daily counts come from the day's last hourly row, peaks from its busiest.
func (s *Store) DailyUsage(ctx context.Context, id *uuid.UUID, days, offsetMinutes int, now time.Time) ([]DayUsage, error) {
	q := fmt.Sprintf(`
		WITH series AS (
			SELECT generate_series(
			  ((($1::timestamptz + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date - ($3 - 1)),
			  (($1::timestamptz + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date, interval '1 day')::date AS day
		), hours AS (
			SELECT u.*, ((u.hour + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date AS day,
			       row_number() OVER (PARTITION BY u.installation_id,
			                          ((u.hour + make_interval(mins => $2)) AT TIME ZONE 'UTC')::date
			                          ORDER BY u.hour DESC) AS rn
			FROM usage_hourly u
			WHERE ($4::uuid IS NULL OR u.installation_id = $4)
			  AND u.hour >= $1::timestamptz - make_interval(days => $3 + 1)
		)
		SELECT to_char(d.day, 'YYYY-MM-DD'),
		       COALESCE(max(h.peak_pos), 0), COALESCE(max(h.peak_inventory), 0),
		       COALESCE(sum(h.today_pos) FILTER (WHERE h.rn = 1), 0)::int,
		       COALESCE(sum(h.today_inventory) FILTER (WHERE h.rn = 1), 0)::int,
		       COALESCE(sum(h.pings_today) FILTER (WHERE h.rn = 1), 0)::int,
		       COALESCE(sum(h.sales_today) FILTER (WHERE h.rn = 1), 0)::int,
		       (SELECT avg(%s) FROM installations i WHERE ($4::uuid IS NULL OR i.id = $4))
		FROM series d LEFT JOIN hours h ON h.day = d.day
		GROUP BY d.day ORDER BY d.day`,
		uptimeSQL(`((d.day::timestamp - make_interval(mins => $2)) AT TIME ZONE 'UTC')`,
			`LEAST($1::timestamptz, ((d.day::timestamp + interval '1 day' - make_interval(mins => $2)) AT TIME ZONE 'UTC'))`))
	rows, err := s.pool.Query(ctx, q, now, offsetMinutes, days, id)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (DayUsage, error) {
		var d DayUsage
		return d, row.Scan(&d.Date, &d.PeakPOS, &d.PeakInventory, &d.UsersPOS, &d.UsersInventory, &d.Pings, &d.Sales, &d.Uptime)
	})
}

// Incidents lists outages, newest first, for one installation or all.
func (s *Store) Incidents(ctx context.Context, id *uuid.UUID, limit int, now time.Time) ([]Incident, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT x.id, x.installation_id, i.name, x.reason, x.started_at, x.ended_at
		FROM incidents x JOIN installations i ON i.id = x.installation_id
		WHERE ($1::uuid IS NULL OR x.installation_id = $1)
		ORDER BY x.started_at DESC LIMIT $2`, id, limit)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Incident, error) {
		var x Incident
		if err := row.Scan(&x.ID, &x.InstallationID, &x.InstallationName, &x.Reason, &x.StartedAt, &x.EndedAt); err != nil {
			return x, err
		}
		end := now
		if x.EndedAt != nil {
			end = *x.EndedAt
		}
		x.DurationSec = end.Sub(x.StartedAt).Seconds()
		return x, nil
	})
	if items == nil {
		items = []Incident{}
	}
	return items, err
}

// Uptime is an installation's uptime over the usual windows.
type Uptime struct {
	H24 *float64 `json:"24h"`
	D7  *float64 `json:"7d"`
	D30 *float64 `json:"30d"`
	D90 *float64 `json:"90d"`
	// Total downtime in the last 30 days.
	Down30dSec float64 `json:"downtime_30d_seconds"`
}

func (s *Store) Uptime(ctx context.Context, id uuid.UUID, now time.Time) (Uptime, error) {
	var u Uptime
	q := fmt.Sprintf(`SELECT %s, %s, %s, %s FROM installations i WHERE i.id = $2`,
		uptimeSQL(`($1::timestamptz - interval '24 hours')`, `$1::timestamptz`),
		uptimeSQL(`($1::timestamptz - interval '7 days')`, `$1::timestamptz`),
		uptimeSQL(`($1::timestamptz - interval '30 days')`, `$1::timestamptz`),
		uptimeSQL(`($1::timestamptz - interval '90 days')`, `$1::timestamptz`))
	if err := s.pool.QueryRow(ctx, q, now, id).Scan(&u.H24, &u.D7, &u.D30, &u.D90); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return u, ErrNotFound
		}
		return u, err
	}
	err := s.pool.QueryRow(ctx, `
		SELECT COALESCE(sum(EXTRACT(EPOCH FROM LEAST(COALESCE(ended_at, $1), $1)
		                         - GREATEST(started_at, $1::timestamptz - interval '30 days'))), 0)::float8
		FROM incidents WHERE installation_id = $2 AND COALESCE(ended_at, $1) > $1::timestamptz - interval '30 days'`,
		now, id).Scan(&u.Down30dSec)
	return u, err
}

// Errors -------------------------------------------------------------------

type ErrorFilter struct {
	InstallationID *uuid.UUID
	Kind           string // "" for both
	App            string // "" for both
	Days           int
	Limit          int
}

// ErrorGroup is the same message from the same app, summed.
type ErrorGroup struct {
	App              string    `json:"app"`
	Kind             string    `json:"kind"`
	Message          string    `json:"message"`
	Count            int       `json:"count"`
	Installations    int       `json:"installations"`
	InstallationName string    `json:"installation_name"` // when only one installation is affected
	Platforms        []string  `json:"platforms"`
	Versions         []string  `json:"versions"`
	FirstAt          time.Time `json:"first_at"`
	LastAt           time.Time `json:"last_at"`
}

func (s *Store) ErrorGroups(ctx context.Context, f ErrorFilter, now time.Time) ([]ErrorGroup, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT e.app, e.kind, e.message, sum(e.count)::int, count(DISTINCT e.installation_id)::int,
		       CASE WHEN count(DISTINCT e.installation_id) = 1 THEN min(i.name) ELSE '' END,
		       array_remove(array_agg(DISTINCT e.platform), ''), array_remove(array_agg(DISTINCT e.app_version), ''),
		       min(e.first_at), max(e.last_at)
		FROM client_errors e JOIN installations i ON i.id = e.installation_id
		WHERE e.last_at > $1::timestamptz - make_interval(days => $2)
		  AND ($3::uuid IS NULL OR e.installation_id = $3)
		  AND ($4 = '' OR e.kind = $4) AND ($5 = '' OR e.app = $5)
		GROUP BY e.app, e.kind, e.message
		ORDER BY sum(e.count) DESC, max(e.last_at) DESC LIMIT $6`,
		now, f.Days, f.InstallationID, f.Kind, f.App, f.Limit)
	if err != nil {
		return nil, err
	}
	items, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (ErrorGroup, error) {
		var g ErrorGroup
		return g, row.Scan(&g.App, &g.Kind, &g.Message, &g.Count, &g.Installations, &g.InstallationName,
			&g.Platforms, &g.Versions, &g.FirstAt, &g.LastAt)
	})
	if items == nil {
		items = []ErrorGroup{}
	}
	return items, err
}

// Prune drops usage and error rows older than the retention period. Outages
// are kept: they're small and make up the uptime history.
func (s *Store) Prune(ctx context.Context, before time.Time) error {
	if _, err := s.pool.Exec(ctx, `DELETE FROM usage_hourly WHERE hour < $1`, before); err != nil {
		return err
	}
	_, err := s.pool.Exec(ctx, `DELETE FROM client_errors WHERE last_at < $1`, before)
	return err
}
