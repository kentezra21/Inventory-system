-- Sign-up codes: the developer creates a shop and gets a one-time code; the
-- shop's server trades it for its installation token. Plus signs that a
-- shop's licence is running on more than one server.

CREATE TABLE signup_codes (
    code_hash       text        PRIMARY KEY,
    installation_id uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    hint            text        NOT NULL, -- last characters, to tell codes apart
    created_at      timestamptz NOT NULL DEFAULT now(),
    expires_at      timestamptz NOT NULL,
    used_at         timestamptz,
    used_from       text        NOT NULL DEFAULT ''
);
CREATE INDEX signup_codes_installation_idx ON signup_codes (installation_id, created_at DESC);

ALTER TABLE installations
    ADD COLUMN activated_at       timestamptz,
    ADD COLUMN activated_from     text NOT NULL DEFAULT '',
    -- Heartbeats from a server process older than the newest one seen: two
    -- servers are using the same token.
    ADD COLUMN overlap_since      timestamptz,
    ADD COLUMN overlap_strikes    integer NOT NULL DEFAULT 0,
    ADD COLUMN clone_suspected_at timestamptz;

-- Shops created before sign-up codes were connected by hand.
UPDATE installations SET activated_at = COALESCE(first_seen_at, created_at);
