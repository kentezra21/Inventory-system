DROP TABLE IF EXISTS receipt_copies;
DROP INDEX IF EXISTS sales_customer_idx;
ALTER TABLE sales DROP COLUMN IF EXISTS customer_phone, DROP COLUMN IF EXISTS customer_name;
DROP TABLE IF EXISTS capture_mode;
DROP INDEX IF EXISTS stock_movements_expiry_idx;
ALTER TABLE stock_movements DROP COLUMN IF EXISTS expiry_date;
