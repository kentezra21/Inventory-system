-- Units of measure: a product is sold by the piece (pcs, the default) or by a
-- measure, in decimals: metres, centimetres or millimetres (cable, pipe,
-- chain), kilograms or grams (meat, nails by weight), litres or millilitres
-- (paint, oil). Sale lines keep the unit they were sold in, like their price
-- and name, so receipts read "2.5 m x 85.00".
ALTER TABLE products ADD COLUMN unit text NOT NULL DEFAULT 'pcs'
    CHECK (unit IN ('pcs', 'm', 'cm', 'mm', 'kg', 'g', 'l', 'ml'));
ALTER TABLE sale_items ADD COLUMN unit text NOT NULL DEFAULT 'pcs';
