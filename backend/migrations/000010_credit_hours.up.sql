-- Phase 15 (Pro): credit sales paid off over time, and worker hours.

-- A sale can be paid partly or wholly "on credit": the customer owes it.
ALTER TYPE payment_method ADD VALUE IF NOT EXISTS 'credit';

-- Money received later against a credit sale. A sale's balance is its
-- credit payment less these; unpaid → partial → paid as they come in.
CREATE TABLE credit_payments (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    sale_id      uuid           NOT NULL REFERENCES sales (id) ON DELETE CASCADE,
    method       text           NOT NULL CHECK (method IN ('cash', 'card', 'mobile', 'other')),
    amount_cents bigint         NOT NULL CHECK (amount_cents > 0),
    reference    text           NOT NULL DEFAULT '',
    received_by  uuid           REFERENCES users (id) ON DELETE SET NULL,
    created_at   timestamptz    NOT NULL DEFAULT now()
);
CREATE INDEX credit_payments_sale_idx ON credit_payments (sale_id);
CREATE INDEX credit_payments_created_idx ON credit_payments (created_at);

-- Worker hours: one row per shift, from clocking in to clocking out.
CREATE TABLE shifts (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    started_at timestamptz NOT NULL DEFAULT now(),
    ended_at   timestamptz,
    -- Who clocked the shift out when it wasn't the worker (a manager closing
    -- a forgotten shift).
    ended_by   uuid        REFERENCES users (id) ON DELETE SET NULL,
    CHECK (ended_at IS NULL OR ended_at >= started_at)
);
-- At most one open shift per person.
CREATE UNIQUE INDEX shifts_open_idx ON shifts (user_id) WHERE ended_at IS NULL;
CREATE INDEX shifts_started_idx ON shifts (started_at);
