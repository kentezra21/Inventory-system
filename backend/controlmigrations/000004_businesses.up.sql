-- One owner with several shops: their shops share a business. Each shop
-- keeps its own server, plan and billing.
CREATE TABLE businesses (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name       text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX businesses_name_key ON businesses (lower(name));

ALTER TABLE installations ADD COLUMN business_id uuid REFERENCES businesses (id) ON DELETE SET NULL;
CREATE INDEX installations_business_idx ON installations (business_id);
