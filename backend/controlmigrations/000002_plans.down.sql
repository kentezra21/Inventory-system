DROP TABLE IF EXISTS signing_keys;
DROP TABLE IF EXISTS payments;
ALTER TABLE installations
    DROP COLUMN IF EXISTS plan,
    DROP COLUMN IF EXISTS features,
    DROP COLUMN IF EXISTS max_devices,
    DROP COLUMN IF EXISTS paid_until,
    DROP COLUMN IF EXISTS grace_days,
    DROP COLUMN IF EXISTS suspended,
    DROP COLUMN IF EXISTS billing_note,
    DROP COLUMN IF EXISTS devices_in_use,
    DROP COLUMN IF EXISTS shop_billing;
