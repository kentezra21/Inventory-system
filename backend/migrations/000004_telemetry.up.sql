-- Usage and error reports from the apps, shipped to the developer's control
-- plane in each heartbeat.

-- One row per user, app and day: who used what, and how much.
CREATE TABLE app_activity (
    user_id    uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    app        text        NOT NULL CHECK (app IN ('pos', 'inventory')),
    day        date        NOT NULL,
    first_seen timestamptz NOT NULL DEFAULT now(),
    last_seen  timestamptz NOT NULL DEFAULT now(),
    pings      integer     NOT NULL DEFAULT 1,
    PRIMARY KEY (user_id, app, day)
);
CREATE INDEX app_activity_last_seen_idx ON app_activity (last_seen);

-- Network errors and crashes the apps report. Repeats are counted, not stored
-- twice. shipped_at is set once the control plane has them.
CREATE TABLE telemetry_events (
    id         bigserial   PRIMARY KEY,
    app        text        NOT NULL CHECK (app IN ('pos', 'inventory')),
    kind       text        NOT NULL CHECK (kind IN ('network_error', 'exception')),
    message    text        NOT NULL,
    count      integer     NOT NULL DEFAULT 1 CHECK (count > 0),
    user_id    uuid        REFERENCES users (id) ON DELETE SET NULL,
    platform   text        NOT NULL DEFAULT '',
    app_version text       NOT NULL DEFAULT '',
    first_at   timestamptz NOT NULL,
    last_at    timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    shipped_at timestamptz
);
CREATE INDEX telemetry_events_unshipped_idx ON telemetry_events (id) WHERE shipped_at IS NULL;
