-- Push alerts (Pro: low-stock phone alerts). Phones signed in as an owner,
-- admin or manager register their Firebase token here; the shop's server
-- sends alerts through the NK Flow control plane, which delivers them even
-- when the phone is away from the shop or the app is closed.
CREATE TABLE push_devices (
    token        text PRIMARY KEY,
    user_id      uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    platform     text        NOT NULL CHECK (platform IN ('android', 'ios')),
    created_at   timestamptz NOT NULL DEFAULT now(),
    last_seen_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX push_devices_user_idx ON push_devices (user_id);

-- When each alert was last pushed, so one product doesn't alert twice in a
-- short time (and only one server replica sends it).
CREATE TABLE push_sent (
    key     text PRIMARY KEY,
    sent_at timestamptz NOT NULL
);
