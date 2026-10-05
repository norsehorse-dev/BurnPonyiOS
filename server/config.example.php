<?php

// BurnPony notes server configuration. Copy to config.php ONE LEVEL ABOVE the
// web root (the API requires it from dirname(__DIR__, 2), so with the web
// root at /var/www/burnpony/public this file lives at
// /var/www/burnpony/config.php). Keep it chmod 600, owned by the web user.

return [
    // PDO connection for the burnpony database (see schema.sql).
    'db_dsn'  => 'mysql:host=localhost;dbname=burnpony;charset=utf8mb4',
    'db_user' => 'burnpony_app',
    'db_pass' => 'change-me',

    // Random secret mixed into rate-limit IP hashing so raw addresses are
    // never stored. Generate once: php -r "echo bin2hex(random_bytes(32));"
    'rate_limit_secret' => 'change-me-64-hex-chars',

    // Creation rate limit per hashed IP per hour.
    'create_limit_per_hour' => 30,

    // Ciphertext envelope size ceiling in bytes. Version 2 envelopes need
    // more room than v1 did (a double-bottom note carries three padded
    // slots); 524288 is what burnpony.app runs.
    'max_ciphertext_bytes' => 524_288,

    // View and expiry policy. Expiry values are seconds; the API clamps
    // every request to this range.
    'max_views' => 100,
    'min_expiry_seconds' => 300,
    'default_expiry_seconds' => 86_400,
    'max_expiry_seconds' => 2_592_000,
];
