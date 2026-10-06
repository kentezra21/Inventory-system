-- Plans, feature switches and billing per shop, and the key that signs
-- entitlements.

ALTER TABLE installations
    ADD COLUMN plan          text    NOT NULL DEFAULT 'basic' CHECK (plan IN ('basic', 'pro')),
    -- Per-shop overrides of the plan's features: {"charts": true, ...}.
    ADD COLUMN features      jsonb   NOT NULL DEFAULT '{}',
    -- Override of the plan's scanning-device limit; null uses the plan's.
    ADD COLUMN max_devices   integer CHECK (max_devices BETWEEN 0 AND 100),
    -- Last paid day; null means billing isn't enforced.
    ADD COLUMN paid_until    date,
    ADD COLUMN grace_days    integer NOT NULL DEFAULT 7 CHECK (grace_days BETWEEN 0 AND 60),
    ADD COLUMN suspended     boolean NOT NULL DEFAULT false,
    ADD COLUMN billing_note  text    NOT NULL DEFAULT '',
    -- As the shop last reported them.
    ADD COLUMN devices_in_use integer NOT NULL DEFAULT 0,
    ADD COLUMN shop_billing   text    NOT NULL DEFAULT '';

-- A payment recorded by the developer.
CREATE TABLE payments (
    id              bigserial   PRIMARY KEY,
    installation_id uuid        NOT NULL REFERENCES installations (id) ON DELETE CASCADE,
    months          integer     NOT NULL CHECK (months BETWEEN 1 AND 24),
    paid_until      date        NOT NULL,
    note            text        NOT NULL DEFAULT '',
    created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX payments_installation_idx ON payments (installation_id, created_at DESC);

-- The Ed25519 key entitlements are signed with. One row, created on first start.
CREATE TABLE signing_keys (
    id          integer     PRIMARY KEY CHECK (id = 1),
    private_key bytea       NOT NULL,
    public_key  bytea       NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);
