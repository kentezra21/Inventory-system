DROP INDEX IF EXISTS stock_movements_ref_idx;
ALTER TABLE sales DROP COLUMN IF EXISTS receipt_no, DROP COLUMN IF EXISTS discount_cents;
