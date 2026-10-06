-- The developer's control plane: who may sign in, which shops report in, and
-- what they report.

CREATE TABLE developers (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email         text        NOT NULL,
    name          text        NOT NULL,
    password_hash text        NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX developers_email_key ON developers (lower(email));

-- One shop's server (one deployment of the API).
CREATE TABLE installations (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name          text        NOT NULL,
    contact       text        NOT NULL DEFAULT '',
    token_hash    text        NOT NULL UNIQUE,
    -- pending: never reported. up / down: as of the last check.
    status        text        NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'up', 'down')),
    status_since  timestamptz NOT NULL DEFAULT now(),
    first_seen_at timestamptz,
    last_seen_at  timestamptz,
    version       text        NOT NULL DEFAULT '',
    started_at    timestamptz,
    db_ok         boolean,
    db_latency_ms double precision,
    usage         jsonb       NOT NULL DEFAULT '{}',
    created_at    timestamptz NOT NULL DEFAULT now()
);

-- A stretch of downtime. ended_at is null while it lasts.
CREATE TABLE incidents (
    id              bigserial   PRIMARY KEY,
    installation_id uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    reason          text        NOT NULL CHECK (reason IN ('no_heartbeat', 'database_down')),
    started_at      timestamptz NOT NULL,
    ended_at        timestamptz
);
CREATE INDEX incidents_installation_idx ON incidents (installation_id, started_at DESC);
CREATE UNIQUE INDEX incidents_one_open_idx ON incidents (installation_id) WHERE ended_at IS NULL;

-- Usage per installation per hour; each heartbeat raises the peaks.
CREATE TABLE usage_hourly (
    installation_id  uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    hour             timestamptz NOT NULL,
    peak_pos         integer     NOT NULL DEFAULT 0,
    peak_inventory   integer     NOT NULL DEFAULT 0,
    today_pos        integer     NOT NULL DEFAULT 0,
    today_inventory  integer     NOT NULL DEFAULT 0,
    pings_today      integer     NOT NULL DEFAULT 0,
    sales_today      integer     NOT NULL DEFAULT 0,
    heartbeats       integer     NOT NULL DEFAULT 0,
    PRIMARY KEY (installation_id, hour)
);

-- Network errors and crashes the shops' apps hit.
CREATE TABLE client_errors (
    id              bigserial   PRIMARY KEY,
    installation_id uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    client_event_id bigint      NOT NULL,
    app             text        NOT NULL,
    kind            text        NOT NULL,
    message         text        NOT NULL,
    count           integer     NOT NULL,
    platform        text        NOT NULL DEFAULT '',
    app_version     text        NOT NULL DEFAULT '',
    first_at        timestamptz NOT NULL,
    last_at         timestamptz NOT NULL,
    received_at     timestamptz NOT NULL DEFAULT now(),
    UNIQUE (installation_id, client_event_id)
);
CREATE INDEX client_errors_last_at_idx ON client_errors (last_at DESC);
