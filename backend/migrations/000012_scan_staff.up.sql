-- Staff who may scan barcodes and enter stock on any device they sign in on,
-- picked by the owner or a manager. They share the plan's scanning slots with
-- registered devices.
ALTER TABLE users ADD COLUMN can_scan boolean NOT NULL DEFAULT false;
