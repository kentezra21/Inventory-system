ALTER TABLE installations
    DROP COLUMN IF EXISTS clone_suspected_at,
    DROP COLUMN IF EXISTS overlap_strikes,
    DROP COLUMN IF EXISTS overlap_since,
    DROP COLUMN IF EXISTS activated_from,
    DROP COLUMN IF EXISTS activated_at;
DROP TABLE IF EXISTS signup_codes;
