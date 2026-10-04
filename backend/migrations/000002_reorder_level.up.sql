-- Reorder level: at or below this on-hand quantity a product counts as low stock.
-- 0 means "no threshold" (only out-of-stock is flagged).
ALTER TABLE products
    ADD COLUMN reorder_level numeric(14, 3) NOT NULL DEFAULT 0 CHECK (reorder_level >= 0);
