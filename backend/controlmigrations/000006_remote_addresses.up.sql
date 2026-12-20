-- Remote addresses: a shop running its own server gets
-- https://<host>, a Cloudflare Tunnel its server connects out through, so
-- its owner and managers reach the shop's apps away from its Wi-Fi.
CREATE TABLE shop_remotes (
    installation_id uuid        PRIMARY KEY REFERENCES installations (id) ON DELETE CASCADE,
    host            text        NOT NULL UNIQUE, -- e.g. mama-duka.nkflow.tech; kept when the shop moves
    tunnel_id       text        NOT NULL,
    tunnel_token    text        NOT NULL,        -- what the shop's cloudflared runs with
    token_hash      text        NOT NULL,        -- the installation token it was made for
    port            int         NOT NULL,        -- the shop server's port on its PC
    created_at      timestamptz NOT NULL DEFAULT now()
);

-- Tunnels to remove: a shop that moved leaves its old tunnel behind, which
-- Cloudflare only deletes once the old PC has disconnected.
CREATE TABLE stale_tunnels (
    tunnel_id  text        PRIMARY KEY,
    since      timestamptz NOT NULL DEFAULT now()
);
