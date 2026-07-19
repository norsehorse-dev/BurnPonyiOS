<?php

// FCM push configuration for the Android client (OPTIONAL: absent file =
// FCM sends silently disabled). Copy to fcm_config.php beside config.php,
// chmod 600. Requires a Firebase service-account JSON with the
// firebase.messaging scope. scripts/setup_fcm.sh verifies the setup by
// minting a real OAuth token.

return [
    'enabled' => true,
    'service_account_path' => '/var/www/burnpony/fcm-service-account.json',
    'project_id' => 'your-firebase-project-id',
    // Writable directory for the cached OAuth token.
    'cache_dir' => '/var/www/burnpony/cache',
    // Overrides for testing only.
    // 'fcm_host'       => 'https://fcm.googleapis.com',
    // 'token_endpoint' => 'https://oauth2.googleapis.com/token',
];
