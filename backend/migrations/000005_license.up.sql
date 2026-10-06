-- The entitlement this shop runs under, as signed by the developer's control
-- plane, and the devices allowed to scan and enter stock.

CREATE TABLE license (
    id          integer     PRIMARY KEY CHECK (id = 1),
    payload     text        NOT NULL,
    signature   text        NOT NULL,
    received_at timestamptz NOT NULL DEFAULT now(),
    -- The latest time this server has seen. Billing is judged against it, so
    -- setting the clock back doesn't undo a lock.
    max_seen_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE capture_devices (
    device_id     text        PRIMARY KEY CHECK (length(device_id) BETWEEN 8 AND 64),
    name          text        NOT NULL DEFAULT '',
    platform      text        NOT NULL DEFAULT '',
    registered_by uuid        REFERENCES users (id) ON DELETE SET NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    last_seen_at  timestamptz NOT NULL DEFAULT now()
);
