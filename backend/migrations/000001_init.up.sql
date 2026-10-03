-- Initial schema for the Inventory + POS system.
-- Money is stored as integer minor units (cents); tax rates as basis points (1600 = 16%).

CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Users & auth ---------------------------------------------------------------

CREATE TYPE user_role AS ENUM ('owner', 'admin', 'manager', 'stock_clerk', 'cashier');

CREATE TABLE users (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email         text        NOT NULL,
    name          text        NOT NULL,
    password_hash text        NOT NULL,
    role          user_role   NOT NULL,
    active        boolean     NOT NULL DEFAULT true,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX users_email_key ON users (lower(email));
CREATE TRIGGER users_updated_at BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE refresh_tokens (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    token_hash text        NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX refresh_tokens_user_idx ON refresh_tokens (user_id);

-- Locations & devices --------------------------------------------------------

CREATE TABLE locations (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name       text        NOT NULL UNIQUE,
    kind       text        NOT NULL DEFAULT 'store' CHECK (kind IN ('store', 'warehouse')),
    active     boolean     NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER locations_updated_at BEFORE UPDATE ON locations
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

INSERT INTO locations (name, kind) VALUES ('Main Store', 'store');

CREATE TABLE devices (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name         text        NOT NULL,
    location_id  uuid        NOT NULL REFERENCES locations (id),
    last_seen_at timestamptz,
    created_at   timestamptz NOT NULL DEFAULT now()
);

-- Catalog --------------------------------------------------------------------

CREATE TABLE categories (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name       text        NOT NULL UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);
CREATE TRIGGER categories_updated_at BEFORE UPDATE ON categories
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE products (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sku         text        NOT NULL UNIQUE,
    name        text        NOT NULL,
    description text        NOT NULL DEFAULT '',
    category_id uuid REFERENCES categories (id),
    price_cents bigint      NOT NULL CHECK (price_cents >= 0),
    cost_cents  bigint      NOT NULL DEFAULT 0 CHECK (cost_cents >= 0),
    tax_rate_bp integer     NOT NULL DEFAULT 0 CHECK (tax_rate_bp BETWEEN 0 AND 10000),
    track_stock boolean     NOT NULL DEFAULT true,
    active      boolean     NOT NULL DEFAULT true,
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    deleted_at  timestamptz
);
CREATE INDEX products_updated_at_idx ON products (updated_at);
CREATE INDEX products_name_idx ON products (lower(name));
CREATE TRIGGER products_updated_at BEFORE UPDATE ON products
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- A barcode belongs to exactly one product; a product may have many barcodes.
-- This table is what links scans in the Inventory app and the POS app.
CREATE TABLE product_barcodes (
    barcode    text PRIMARY KEY,
    product_id uuid        NOT NULL REFERENCES products (id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX product_barcodes_product_idx ON product_barcodes (product_id);

-- Barcode changes bump the product's updated_at so catalog sync picks them up.
CREATE OR REPLACE FUNCTION touch_product_from_barcode() RETURNS trigger AS $$
BEGIN
    UPDATE products SET updated_at = now()
    WHERE id = COALESCE(NEW.product_id, OLD.product_id);
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER product_barcodes_touch AFTER INSERT OR UPDATE OR DELETE ON product_barcodes
    FOR EACH ROW EXECUTE FUNCTION touch_product_from_barcode();

-- Stock ----------------------------------------------------------------------

CREATE TABLE stock_levels (
    product_id  uuid           NOT NULL REFERENCES products (id),
    location_id uuid           NOT NULL REFERENCES locations (id),
    qty         numeric(14, 3) NOT NULL DEFAULT 0,
    updated_at  timestamptz    NOT NULL DEFAULT now(),
    PRIMARY KEY (product_id, location_id)
);

CREATE TYPE stock_movement_type AS ENUM (
    'receive', 'sale', 'adjust', 'transfer_in', 'transfer_out', 'return'
);

-- Append-only ledger; stock_levels is updated in the same transaction.
CREATE TABLE stock_movements (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id  uuid                NOT NULL REFERENCES products (id),
    location_id uuid                NOT NULL REFERENCES locations (id),
    delta       numeric(14, 3)      NOT NULL,
    type        stock_movement_type NOT NULL,
    ref_type    text,
    ref_id      uuid,
    note        text                NOT NULL DEFAULT '',
    user_id     uuid REFERENCES users (id),
    created_at  timestamptz         NOT NULL DEFAULT now()
);
CREATE INDEX stock_movements_product_idx ON stock_movements (product_id, created_at);

-- Sales ----------------------------------------------------------------------

CREATE TYPE sale_status AS ENUM ('completed', 'voided', 'refunded');
CREATE TYPE payment_method AS ENUM ('cash', 'card', 'mobile', 'other');

CREATE TABLE sales (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    client_sale_id   uuid        NOT NULL UNIQUE, -- generated on the POS; makes offline sync idempotent
    device_id        uuid REFERENCES devices (id),
    location_id      uuid        NOT NULL REFERENCES locations (id),
    cashier_id       uuid        NOT NULL REFERENCES users (id),
    subtotal_cents   bigint      NOT NULL,
    tax_cents        bigint      NOT NULL,
    total_cents      bigint      NOT NULL,
    status           sale_status NOT NULL DEFAULT 'completed',
    needs_review     boolean     NOT NULL DEFAULT false, -- e.g. sold while stock went negative offline
    created_at       timestamptz NOT NULL,               -- time of sale on the POS
    synced_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sales_location_created_idx ON sales (location_id, created_at);
CREATE INDEX sales_cashier_created_idx ON sales (cashier_id, created_at);

CREATE TABLE sale_items (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sale_id          uuid           NOT NULL REFERENCES sales (id) ON DELETE CASCADE,
    product_id       uuid           NOT NULL REFERENCES products (id),
    name             text           NOT NULL, -- snapshot at time of sale
    qty              numeric(14, 3) NOT NULL,
    unit_price_cents bigint         NOT NULL,
    unit_cost_cents  bigint         NOT NULL,
    tax_rate_bp      integer        NOT NULL,
    line_total_cents bigint         NOT NULL
);
CREATE INDEX sale_items_sale_idx ON sale_items (sale_id);
CREATE INDEX sale_items_product_idx ON sale_items (product_id);

CREATE TABLE payments (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sale_id      uuid           NOT NULL REFERENCES sales (id) ON DELETE CASCADE,
    method       payment_method NOT NULL,
    amount_cents bigint         NOT NULL,
    reference    text           NOT NULL DEFAULT '',
    created_at   timestamptz    NOT NULL DEFAULT now()
);
CREATE INDEX payments_sale_idx ON payments (sale_id);
