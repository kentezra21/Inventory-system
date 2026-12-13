-- People can report an issue from the apps; it travels with the error reports.
ALTER TABLE telemetry_events DROP CONSTRAINT IF EXISTS telemetry_events_kind_check;
ALTER TABLE telemetry_events ADD CONSTRAINT telemetry_events_kind_check
    CHECK (kind IN ('network_error', 'exception', 'user_report'));
