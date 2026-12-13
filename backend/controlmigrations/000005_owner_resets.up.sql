-- Owner password resets: the developer gives a shop's owner, who forgot their
-- password, a one-time code; the shop's server has it checked here before
-- letting the owner choose a new password.

CREATE TABLE owner_reset_codes (
    code_hash       text        PRIMARY KEY,
    installation_id uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    hint            text        NOT NULL, -- last characters, to tell codes apart
    created_at      timestamptz NOT NULL DEFAULT now(),
    expires_at      timestamptz NOT NULL,
    used_at         timestamptz
);
CREATE INDEX owner_reset_codes_installation_idx ON owner_reset_codes (installation_id, created_at DESC);
