-- Phase 11: shop-wide settings, starting with the receipt header and footer
-- every till prints.
CREATE TABLE shop_settings (
    key        text        PRIMARY KEY,
    value      jsonb       NOT NULL,
    updated_by uuid        REFERENCES users (id) ON DELETE SET NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);
