CREATE TABLE IF NOT EXISTS fcm_registrations (
    note_id CHAR(22) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    fcm_token VARCHAR(300) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (note_id, fcm_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
