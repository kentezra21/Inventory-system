DELETE FROM telemetry_events WHERE kind = 'user_report';
ALTER TABLE telemetry_events DROP CONSTRAINT IF EXISTS telemetry_events_kind_check;
ALTER TABLE telemetry_events ADD CONSTRAINT telemetry_events_kind_check
    CHECK (kind IN ('network_error', 'exception'));
