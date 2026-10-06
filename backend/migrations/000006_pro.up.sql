-- Phase 10: stock capture mode, expiry dates, customers on sales, and the
-- receipt-copy audit trail.

-- Expiry date of the goods in a delivery (receive movements only).
ALTER TABLE stock_movements ADD COLUMN expiry_date date;
CREATE INDEX stock_movements_expiry_idx ON stock_movements (expiry_date) WHERE expiry_date IS NOT NULL;

-- Stock entry and stock checks only work while a manager has capture mode on.
CREATE TABLE capture_mode (
    id         integer     PRIMARY KEY CHECK (id = 1),
    on_since   timestamptz,          -- null: off
    on_until   timestamptz,          -- null: until turned off
    changed_by uuid        REFERENCES users (id) ON DELETE SET NULL,
    changed_at timestamptz NOT NULL DEFAULT now()
);

-- An optional customer on a sale, for customer reports.
ALTER TABLE sales
    ADD COLUMN customer_name  text NOT NULL DEFAULT '',
    ADD COLUMN customer_phone text NOT NULL DEFAULT '';
CREATE INDEX sales_customer_idx ON sales (customer_phone, created_at) WHERE customer_phone <> '';

-- Who opened or reprinted which receipt, for auditing.
CREATE TABLE receipt_copies (
    id         bigserial   PRIMARY KEY,
    sale_id    uuid        NOT NULL REFERENCES sales (id) ON DELETE CASCADE,
    user_id    uuid        REFERENCES users (id) ON DELETE SET NULL,
    reason     text        NOT NULL DEFAULT '',
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX receipt_copies_sale_idx ON receipt_copies (sale_id, created_at);
