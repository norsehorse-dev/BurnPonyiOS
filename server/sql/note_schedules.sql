-- BurnPony time-window notes (envelope v2 "available after").
-- Only scheduled notes get a row. The API LEFT JOINs this table on every
-- create, fetch, and status call, so it must exist before the 2.0 API is
-- deployed. cron/sweep.php removes rows whose note is gone.
-- Idempotent per house convention: CREATE TABLE IF NOT EXISTS, never ALTER.
CREATE TABLE IF NOT EXISTS note_schedules (
    note_id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    available_at DATETIME NOT NULL,
    PRIMARY KEY (note_id),
    KEY idx_available (available_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
