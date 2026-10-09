DROP TABLE IF EXISTS shifts;
DROP TABLE IF EXISTS credit_payments;
-- Postgres can't drop an enum value; sales paid on credit keep it.
