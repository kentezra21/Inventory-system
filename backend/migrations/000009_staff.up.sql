-- Phase 14: employees join with a code from a manager. Employees use the
-- till; a manager can also let one use the Inventory app for stock taking.
-- The owner (or an admin) can also make codes that create managers.
ALTER TABLE users ADD COLUMN inventory_access boolean NOT NULL DEFAULT false;

CREATE TABLE staff_invites (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code_hash        text        NOT NULL UNIQUE,
    hint             text        NOT NULL,
    role             user_role   NOT NULL DEFAULT 'cashier' CHECK (role IN ('cashier', 'manager')),
    inventory_access boolean     NOT NULL DEFAULT false,
    created_by       uuid        REFERENCES users (id) ON DELETE SET NULL,
    created_at       timestamptz NOT NULL DEFAULT now(),
    expires_at       timestamptz NOT NULL,
    used_at          timestamptz,
    used_by          uuid        REFERENCES users (id) ON DELETE SET NULL
);
