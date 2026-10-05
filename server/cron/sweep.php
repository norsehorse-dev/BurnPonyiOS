<?php

//
// BurnPony housekeeping sweep. Run every 5 minutes from /etc/cron.d/burnpony.
// Deletes expired note rows, orphaned receipts, and stale rate-limit state.
//

declare(strict_types=1);

$config = require dirname(__DIR__) . '/config.php';

$pdo = new PDO($config['db_dsn'], $config['db_user'], $config['db_pass'], [
    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
]);

$expired = $pdo->exec('DELETE FROM notes WHERE expires_at < UTC_TIMESTAMP()');
$orphans = $pdo->exec(
    'DELETE r FROM receipts r LEFT JOIN notes n ON n.id = r.note_id WHERE n.id IS NULL'
);
$stale = $pdo->exec(
    'DELETE FROM rate_limits WHERE window_start < UTC_TIMESTAMP() - INTERVAL 2 HOUR'
);

if (in_array('-v', $argv ?? [], true)) {
    echo "expired notes: {$expired}, orphaned receipts: {$orphans}, stale rate rows: {$stale}\n";
}

$orphanPush = $pdo->exec(
    'DELETE pr FROM push_registrations pr LEFT JOIN notes n ON n.id = pr.note_id WHERE n.id IS NULL'
);
if (in_array('-v', $argv ?? [], true)) {
    echo "orphaned push registrations: {$orphanPush}\n";
}

$orphanFcm = $pdo->exec(
    'DELETE fr FROM fcm_registrations fr LEFT JOIN notes n ON n.id = fr.note_id WHERE n.id IS NULL'
);
if (in_array('-v', $argv ?? [], true)) {
    echo "orphaned fcm registrations: {$orphanFcm}\n";
}

$orphanSched = $pdo->exec(
    'DELETE s FROM note_schedules s LEFT JOIN notes n ON n.id = s.note_id WHERE n.id IS NULL'
);
if (in_array('-v', $argv ?? [], true)) {
    echo "orphaned note schedules: {$orphanSched}\n";
}

$oldReports = $pdo->exec(
    'DELETE FROM abuse_reports WHERE created_at < UTC_TIMESTAMP() - INTERVAL 30 DAY'
);
if (in_array('-v', $argv ?? [], true)) {
    echo "expired abuse reports: {$oldReports}\n";
}
