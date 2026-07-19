<?php

// APNs read-receipt push configuration (OPTIONAL: absent file = receipts
// silently disabled, everything else works). Copy to apns_config.php inside
// server/lib's parent directory (/var/www/burnpony/apns_config.php), chmod
// 600. Requires an APNs auth key (.p8) from developer.apple.com; the same
// key serves both the production and development gateways.

return [
    'enabled'  => true,
    'key_path' => '/var/www/burnpony/AuthKey_XXXXXXXXXX.p8',
    'key_id'   => 'XXXXXXXXXX',
    'team_id'  => 'YYYYYYYYYY',
    // The app's bundle identifier.
    'topic'    => 'com.burnpony.app',
    // Override the gateways only for testing; the defaults are Apple's.
    // 'host'         => 'https://api.push.apple.com',
    // 'sandbox_host' => 'https://api.development.push.apple.com',
];
