-- Phase 12: how this shop is connected to the developer's control plane,
-- received when the owner activates with a sign-up code.
CREATE TABLE control_link (
    id              integer     PRIMARY KEY CHECK (id = 1),
    installation_id uuid        NOT NULL,
    shop_name       text        NOT NULL DEFAULT '',
    token           text        NOT NULL,
    public_key      text        NOT NULL,
    activated_by    uuid        REFERENCES users (id) ON DELETE SET NULL,
    activated_at    timestamptz NOT NULL DEFAULT now()
);
