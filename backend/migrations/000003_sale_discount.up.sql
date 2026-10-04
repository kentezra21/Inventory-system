-- Sale-level discount entered at the till, and a human-friendly receipt number.
ALTER TABLE sales
    ADD COLUMN discount_cents bigint NOT NULL DEFAULT 0 CHECK (discount_cents >= 0),
    ADD COLUMN receipt_no     bigint GENERATED ALWAYS AS IDENTITY UNIQUE;

-- Stock movements written by a sale point back at it.
CREATE INDEX stock_movements_ref_idx ON stock_movements (ref_type, ref_id);
