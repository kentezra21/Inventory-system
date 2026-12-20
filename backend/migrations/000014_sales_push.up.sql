-- Sales alerts (Pro): each phone chooses whether it gets a notification for
-- sales as well as low stock. Owners' and admins' phones start on; managers'
-- start off, so a busy shop doesn't buzz every manager.
ALTER TABLE push_devices ADD COLUMN sales_alerts boolean NOT NULL DEFAULT false;
UPDATE push_devices d SET sales_alerts = true FROM users u WHERE u.id = d.user_id AND u.role IN ('owner', 'admin');
