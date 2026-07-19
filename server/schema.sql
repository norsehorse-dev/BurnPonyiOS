CREATE TABLE IF NOT EXISTS notes (
    id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    ciphertext MEDIUMBLOB NULL,
    created_at DATETIME NOT NULL,
    expires_at DATETIME NOT NULL,
    burned_at DATETIME NULL,
    views_allowed INT NOT NULL DEFAULT 1,
    views_used INT NOT NULL DEFAULT 0,
    receipt_enabled TINYINT(1) NOT NULL DEFAULT 0,
    management_token_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    PRIMARY KEY (id),
    KEY idx_expires (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS receipts (
    id BIGINT NOT NULL AUTO_INCREMENT,
    note_id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    opened_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    KEY idx_note (note_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS rate_limits (
    ip_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    window_start DATETIME NOT NULL,
    hits INT NOT NULL DEFAULT 1,
    PRIMARY KEY (ip_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS push_registrations (
    note_id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    apns_token VARCHAR(200) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    sandbox TINYINT(1) NOT NULL DEFAULT 0,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (note_id, apns_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS abuse_reports (
    id BIGINT NOT NULL AUTO_INCREMENT,
    note_id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    reason TEXT NULL,
    created_at DATETIME NOT NULL,
    reviewed TINYINT(1) NOT NULL DEFAULT 0,
    PRIMARY KEY (id),
    KEY idx_note (note_id),
    KEY idx_reviewed (reviewed)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
