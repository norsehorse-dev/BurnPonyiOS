<?php

//
// BurnPony API v1
//
// Endpoints:
//   POST   /api/notes                create note, returns id + management token
//   GET    /api/notes/{id}           fetch ciphertext, counts a view, burns on last view
//   DELETE /api/notes/{id}           early burn, requires X-Management-Token
//   GET    /api/notes/{id}/status    sender status, requires X-Management-Token
//
// The server stores only ciphertext it cannot read. Burned, expired, and
// never-existed notes all return an identical 404 so responses reveal
// nothing about whether a note ever existed.
//

declare(strict_types=1);

$config = require dirname(__DIR__, 2) . '/config.php';
require dirname(__DIR__, 2) . '/lib/apns.php';
require dirname(__DIR__, 2) . '/lib/fcm.php';

const ID_PATTERN = '[A-Za-z0-9_-]{22}';

header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');

function jsonOut(int $status, array $data): never
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($data, JSON_UNESCAPED_SLASHES);
    exit;
}

function notFound(): never
{
    jsonOut(404, ['error' => 'not_found']);
}

function db(array $config): PDO
{
    return new PDO($config['db_dsn'], $config['db_user'], $config['db_pass'], [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_EMULATE_PREPARES => false,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
    ]);
}

function utcIso(?string $dt): ?string
{
    if ($dt === null) {
        return null;
    }
    return str_replace(' ', 'T', $dt) . 'Z';
}

function managementTokenFromHeader(): ?string
{
    $token = $_SERVER['HTTP_X_MANAGEMENT_TOKEN'] ?? '';
    if (!is_string($token) || !preg_match('/^[a-f0-9]{64}$/', $token)) {
        return null;
    }
    return $token;
}

function enforceCreateRateLimit(PDO $pdo, array $config): void
{
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    $hash = hash('sha256', $config['rate_limit_secret'] . '|' . $ip);
    $stmt = $pdo->prepare(
        'INSERT INTO rate_limits (ip_hash, window_start, hits)
         VALUES (:h, UTC_TIMESTAMP(), 1)
         ON DUPLICATE KEY UPDATE
             hits = IF(window_start < UTC_TIMESTAMP() - INTERVAL 1 HOUR, 1, hits + 1),
             window_start = IF(window_start < UTC_TIMESTAMP() - INTERVAL 1 HOUR, UTC_TIMESTAMP(), window_start)'
    );
    $stmt->execute([':h' => $hash]);
    $stmt = $pdo->prepare('SELECT hits FROM rate_limits WHERE ip_hash = :h');
    $stmt->execute([':h' => $hash]);
    $hits = (int) $stmt->fetchColumn();
    if ($hits > $config['create_limit_per_hour']) {
        jsonOut(429, ['error' => 'rate_limited']);
    }
}

function createNote(PDO $pdo, array $config): never
{
    enforceCreateRateLimit($pdo, $config);

    $raw = file_get_contents('php://input');
    if ($raw === false || strlen($raw) > $config['max_ciphertext_bytes'] + 4096) {
        jsonOut(413, ['error' => 'too_large']);
    }
    $body = json_decode($raw, true);
    if (!is_array($body)) {
        jsonOut(400, ['error' => 'bad_request']);
    }

    $ciphertext = $body['ciphertext'] ?? null;
    if (!is_string($ciphertext) || $ciphertext === '' || strlen($ciphertext) > $config['max_ciphertext_bytes']) {
        jsonOut(400, ['error' => 'bad_ciphertext']);
    }
    $envelope = json_decode($ciphertext, true);
    if (!is_array($envelope)) {
        jsonOut(400, ['error' => 'bad_ciphertext']);
    }

    $views = $body['views_allowed'] ?? 1;
    if (!is_int($views) || $views < 1 || $views > $config['max_views']) {
        jsonOut(400, ['error' => 'bad_views_allowed']);
    }

    $expiresIn = $body['expires_in'] ?? $config['default_expiry_seconds'];
    if (!is_int($expiresIn) || $expiresIn < $config['min_expiry_seconds'] || $expiresIn > $config['max_expiry_seconds']) {
        jsonOut(400, ['error' => 'bad_expires_in']);
    }

    $receiptEnabled = $body['receipt_enabled'] ?? false;
    if (!is_bool($receiptEnabled)) {
        jsonOut(400, ['error' => 'bad_receipt_enabled']);
    }

    // Optional time-window: opens the note only after available_in seconds.
    // Must fall before the note expires, or it could never open.
    $availableIn = $body['available_in'] ?? null;
    if ($availableIn !== null) {
        if (!is_int($availableIn) || $availableIn < 1
            || $availableIn >= $expiresIn
            || $availableIn > $config['max_expiry_seconds']) {
            jsonOut(400, ['error' => 'bad_available_in']);
        }
    }

    $id = rtrim(strtr(base64_encode(random_bytes(16)), '+/', '-_'), '=');
    $token = bin2hex(random_bytes(32));
    $tokenHash = hash('sha256', $token);

    $stmt = $pdo->prepare(
        'INSERT INTO notes (id, ciphertext, created_at, expires_at, views_allowed, receipt_enabled, management_token_hash)
         VALUES (:id, :ct, UTC_TIMESTAMP(), UTC_TIMESTAMP() + INTERVAL :exp SECOND, :views, :receipt, :hash)'
    );
    $stmt->execute([
        ':id' => $id,
        ':ct' => $ciphertext,
        ':exp' => $expiresIn,
        ':views' => $views,
        ':receipt' => $receiptEnabled ? 1 : 0,
        ':hash' => $tokenHash,
    ]);

    if ($availableIn !== null) {
        $stmt = $pdo->prepare(
            'INSERT INTO note_schedules (note_id, available_at)
             VALUES (:id, UTC_TIMESTAMP() + INTERVAL :avail SECOND)'
        );
        $stmt->execute([':id' => $id, ':avail' => $availableIn]);
    }

    $stmt = $pdo->prepare(
        'SELECT n.expires_at, s.available_at
         FROM notes n LEFT JOIN note_schedules s ON s.note_id = n.id
         WHERE n.id = :id'
    );
    $stmt->execute([':id' => $id]);
    $meta = $stmt->fetch();

    jsonOut(201, [
        'id' => $id,
        'management_token' => $token,
        'expires_at' => utcIso($meta['expires_at']),
        'available_at' => utcIso($meta['available_at'] ?? null),
    ]);
}

function fetchNote(PDO $pdo, string $id): never
{
    $pdo->beginTransaction();
    try {
        // A time-windowed note before its available_at is withheld exactly like a
        // missing note: the row is simply not returned, so the response stays an
        // identical 404 and reveals nothing about the note's existence.
        $stmt = $pdo->prepare(
            'SELECT n.ciphertext, n.views_allowed, n.views_used, n.receipt_enabled
             FROM notes n
             LEFT JOIN note_schedules s ON s.note_id = n.id
             WHERE n.id = :id AND n.ciphertext IS NOT NULL AND n.expires_at > UTC_TIMESTAMP()
               AND (s.available_at IS NULL OR s.available_at <= UTC_TIMESTAMP())
             FOR UPDATE'
        );
        $stmt->execute([':id' => $id]);
        $row = $stmt->fetch();
        if ($row === false) {
            $pdo->rollBack();
            notFound();
        }

        $newViews = (int) $row['views_used'] + 1;
        if ($newViews >= (int) $row['views_allowed']) {
            $stmt = $pdo->prepare(
                'UPDATE notes SET ciphertext = NULL, views_used = :v, burned_at = UTC_TIMESTAMP() WHERE id = :id'
            );
        } else {
            $stmt = $pdo->prepare('UPDATE notes SET views_used = :v WHERE id = :id');
        }
        $stmt->execute([':v' => $newViews, ':id' => $id]);

        if ((int) $row['receipt_enabled'] === 1) {
            $stmt = $pdo->prepare('INSERT INTO receipts (note_id, opened_at) VALUES (:id, UTC_TIMESTAMP())');
            $stmt->execute([':id' => $id]);
        }

        $pdo->commit();
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }

    if ((int) $row['receipt_enabled'] === 1) {
        apnsNotifyNoteOpened($pdo, $id);
        fcmNotifyNoteOpened($pdo, $id);
    }

    jsonOut(200, [
        'ciphertext' => $row['ciphertext'],
        'receipt_enabled' => (int) $row['receipt_enabled'] === 1,
    ]);
}

function burnNote(PDO $pdo, string $id): never
{
    $token = managementTokenFromHeader();
    if ($token === null) {
        notFound();
    }
    $stmt = $pdo->prepare(
        'UPDATE notes SET ciphertext = NULL, burned_at = UTC_TIMESTAMP()
         WHERE id = :id AND management_token_hash = :hash AND ciphertext IS NOT NULL'
    );
    $stmt->execute([':id' => $id, ':hash' => hash('sha256', $token)]);
    if ($stmt->rowCount() === 0) {
        notFound();
    }
    jsonOut(200, ['burned' => true]);
}

function noteStatus(PDO $pdo, string $id): never
{
    $token = managementTokenFromHeader();
    if ($token === null) {
        notFound();
    }
    $stmt = $pdo->prepare(
        'SELECT n.views_allowed, n.views_used, n.receipt_enabled, n.created_at, n.expires_at, n.burned_at,
                (n.ciphertext IS NULL) AS burned, s.available_at
         FROM notes n
         LEFT JOIN note_schedules s ON s.note_id = n.id
         WHERE n.id = :id AND n.management_token_hash = :hash'
    );
    $stmt->execute([':id' => $id, ':hash' => hash('sha256', $token)]);
    $row = $stmt->fetch();
    if ($row === false) {
        notFound();
    }

    $receipts = [];
    if ((int) $row['receipt_enabled'] === 1) {
        $stmt = $pdo->prepare('SELECT opened_at FROM receipts WHERE note_id = :id ORDER BY opened_at ASC');
        $stmt->execute([':id' => $id]);
        foreach ($stmt->fetchAll() as $r) {
            $receipts[] = utcIso($r['opened_at']);
        }
    }

    jsonOut(200, [
        'views_allowed' => (int) $row['views_allowed'],
        'views_used' => (int) $row['views_used'],
        'receipt_enabled' => (int) $row['receipt_enabled'] === 1,
        'burned' => (int) $row['burned'] === 1,
        'created_at' => utcIso($row['created_at']),
        'expires_at' => utcIso($row['expires_at']),
        'available_at' => utcIso($row['available_at'] ?? null),
        'burned_at' => utcIso($row['burned_at']),
        'receipts' => $receipts,
    ]);
}

//
// Push registration. Two body shapes share this endpoint:
//   Legacy (shipped iOS app, UNCHANGED): {"apns_token": "...", "sandbox": bool}
//   FCM (Android standard flavor):      {"platform": "fcm", "token": "..."}
// A combined cap of 5 registrations per note applies across both tables.
//
const FCM_TOKEN_PATTERN = '/^[A-Za-z0-9:_-]{50,300}$/';

function combinedRegistrationCount(PDO $pdo, string $id, string $excludeApns, string $excludeFcm): int
{
    $stmt = $pdo->prepare('SELECT COUNT(*) FROM push_registrations WHERE note_id = :id AND apns_token <> :tok');
    $stmt->execute([':id' => $id, ':tok' => $excludeApns]);
    $count = (int) $stmt->fetchColumn();
    $stmt = $pdo->prepare('SELECT COUNT(*) FROM fcm_registrations WHERE note_id = :id AND fcm_token <> :tok');
    $stmt->execute([':id' => $id, ':tok' => $excludeFcm]);
    return $count + (int) $stmt->fetchColumn();
}

function registerPush(PDO $pdo, string $id): never
{
    $token = managementTokenFromHeader();
    if ($token === null) {
        notFound();
    }
    $stmt = $pdo->prepare('SELECT 1 FROM notes WHERE id = :id AND management_token_hash = :hash');
    $stmt->execute([':id' => $id, ':hash' => hash('sha256', $token)]);
    if ($stmt->fetch() === false) {
        notFound();
    }

    $body = json_decode((string) file_get_contents('php://input'), true);
    if (!is_array($body)) {
        jsonOut(400, ['error' => 'bad_request']);
    }

    if (($body['platform'] ?? null) === 'fcm') {
        $fcmToken = $body['token'] ?? null;
        if (!is_string($fcmToken) || !preg_match(FCM_TOKEN_PATTERN, $fcmToken)) {
            jsonOut(400, ['error' => 'bad_fcm_token']);
        }
        if (combinedRegistrationCount($pdo, $id, '', $fcmToken) >= 5) {
            jsonOut(400, ['error' => 'too_many_registrations']);
        }
        $stmt = $pdo->prepare(
            'INSERT INTO fcm_registrations (note_id, fcm_token, created_at)
             VALUES (:id, :tok, UTC_TIMESTAMP())
             ON DUPLICATE KEY UPDATE created_at = created_at'
        );
        $stmt->execute([':id' => $id, ':tok' => $fcmToken]);
        jsonOut(200, ['registered' => true]);
    }

    $apnsToken = $body['apns_token'] ?? null;
    if (!is_string($apnsToken) || !preg_match('/^[a-f0-9]{32,200}$/i', $apnsToken)) {
        jsonOut(400, ['error' => 'bad_apns_token']);
    }
    $sandbox = $body['sandbox'] ?? false;
    if (!is_bool($sandbox)) {
        jsonOut(400, ['error' => 'bad_sandbox']);
    }

    if (combinedRegistrationCount($pdo, $id, strtolower($apnsToken), '') >= 5) {
        jsonOut(400, ['error' => 'too_many_registrations']);
    }

    $stmt = $pdo->prepare(
        'INSERT INTO push_registrations (note_id, apns_token, sandbox, created_at)
         VALUES (:id, :tok, :sandbox, UTC_TIMESTAMP())
         ON DUPLICATE KEY UPDATE sandbox = :sandbox2'
    );
    $stmt->execute([
        ':id' => $id,
        ':tok' => strtolower($apnsToken),
        ':sandbox' => $sandbox ? 1 : 0,
        ':sandbox2' => $sandbox ? 1 : 0,
    ]);
    jsonOut(200, ['registered' => true]);
}

function updateNoteExpiry(PDO $pdo, string $id): never
{
    $token = managementTokenFromHeader();
    if ($token === null) {
        notFound();
    }
    $body = json_decode((string) file_get_contents('php://input'), true);
    if (!is_array($body)) {
        jsonOut(400, ['error' => 'bad_request']);
    }
    $expiresIn = $body['expires_in'] ?? null;
    if (!is_int($expiresIn) || $expiresIn < 300 || $expiresIn > 2592000) {
        jsonOut(400, ['error' => 'bad_expires_in']);
    }

    // Only living notes can be re-timed. Check-then-update rather than
    // relying on UPDATE rowCount, which MySQL reports as zero when the new
    // expiry happens to equal the old one to the second.
    $stmt = $pdo->prepare(
        'SELECT 1 FROM notes
         WHERE id = :id AND management_token_hash = :hash AND ciphertext IS NOT NULL'
    );
    $stmt->execute([':id' => $id, ':hash' => hash('sha256', $token)]);
    if ($stmt->fetch() === false) {
        notFound();
    }
    $stmt = $pdo->prepare(
        'UPDATE notes SET expires_at = DATE_ADD(UTC_TIMESTAMP(), INTERVAL :sec SECOND)
         WHERE id = :id AND management_token_hash = :hash AND ciphertext IS NOT NULL'
    );
    $stmt->execute([':sec' => $expiresIn, ':id' => $id, ':hash' => hash('sha256', $token)]);
    $stmt = $pdo->prepare('SELECT expires_at FROM notes WHERE id = :id');
    $stmt->execute([':id' => $id]);
    jsonOut(200, ['expires_at' => utcIso((string) $stmt->fetchColumn())]);
}

function unregisterPush(PDO $pdo, string $id): never
{
    $token = managementTokenFromHeader();
    if ($token === null) {
        notFound();
    }
    $stmt = $pdo->prepare('SELECT 1 FROM notes WHERE id = :id AND management_token_hash = :hash');
    $stmt->execute([':id' => $id, ':hash' => hash('sha256', $token)]);
    if ($stmt->fetch() === false) {
        notFound();
    }
    $body = json_decode((string) file_get_contents('php://input'), true);
    if (!is_array($body)) {
        jsonOut(400, ['error' => 'bad_request']);
    }

    if (($body['platform'] ?? null) === 'fcm') {
        $fcmToken = $body['token'] ?? null;
        if (!is_string($fcmToken) || !preg_match(FCM_TOKEN_PATTERN, $fcmToken)) {
            jsonOut(400, ['error' => 'bad_fcm_token']);
        }
        $stmt = $pdo->prepare('DELETE FROM fcm_registrations WHERE note_id = :id AND fcm_token = :tok');
        $stmt->execute([':id' => $id, ':tok' => $fcmToken]);
        jsonOut(200, ['registered' => false]);
    }

    $apnsToken = $body['apns_token'] ?? null;
    if (!is_string($apnsToken) || !preg_match('/^[a-f0-9]{32,200}$/i', $apnsToken)) {
        jsonOut(400, ['error' => 'bad_apns_token']);
    }
    $stmt = $pdo->prepare('DELETE FROM push_registrations WHERE note_id = :id AND apns_token = :tok');
    $stmt->execute([':id' => $id, ':tok' => strtolower($apnsToken)]);
    jsonOut(200, ['registered' => false]);
}

function enforceReportRateLimit(PDO $pdo, array $config): void
{
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    $hash = hash('sha256', $config['rate_limit_secret'] . '|report|' . $ip);
    $stmt = $pdo->prepare(
        'INSERT INTO rate_limits (ip_hash, window_start, hits)
         VALUES (:h, UTC_TIMESTAMP(), 1)
         ON DUPLICATE KEY UPDATE
             hits = IF(window_start < UTC_TIMESTAMP() - INTERVAL 1 HOUR, 1, hits + 1),
             window_start = IF(window_start < UTC_TIMESTAMP() - INTERVAL 1 HOUR, UTC_TIMESTAMP(), window_start)'
    );
    $stmt->execute([':h' => $hash]);
    $stmt = $pdo->prepare('SELECT hits FROM rate_limits WHERE ip_hash = :h');
    $stmt->execute([':h' => $hash]);
    if ((int) $stmt->fetchColumn() > 10) {
        jsonOut(429, ['error' => 'rate_limited']);
    }
}

function reportNote(PDO $pdo, array $config, string $id): never
{
    enforceReportRateLimit($pdo, $config);

    $body = json_decode((string) file_get_contents('php://input'), true);
    $reason = null;
    if (is_array($body) && isset($body['reason']) && is_string($body['reason'])) {
        $trimmed = trim($body['reason']);
        if ($trimmed !== '' && preg_match('/^.{1,500}/us', $trimmed, $m)) {
            $reason = $m[0];
        }
    }

    // The response is identical whether or not the note exists; a report
    // must never become an existence oracle.
    $stmt = $pdo->prepare('SELECT 1 FROM notes WHERE id = :id');
    $stmt->execute([':id' => $id]);
    if ($stmt->fetch() !== false) {
        $stmt = $pdo->prepare(
            'INSERT INTO abuse_reports (note_id, reason, created_at) VALUES (:id, :reason, UTC_TIMESTAMP())'
        );
        $stmt->execute([':id' => $id, ':reason' => $reason]);
    }

    jsonOut(200, ['received' => true]);
}

try {
    $method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
    $path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
    $path = preg_replace('#^/api#', '', $path ?? '');
    $pdo = db($config);

    if ($method === 'POST' && $path === '/notes') {
        createNote($pdo, $config);
    }
    if (preg_match('#^/notes/(' . ID_PATTERN . ')$#', $path, $m)) {
        if ($method === 'GET') {
            fetchNote($pdo, $m[1]);
        }
        if ($method === 'DELETE') {
            burnNote($pdo, $m[1]);
        }
        if ($method === 'PATCH') {
            updateNoteExpiry($pdo, $m[1]);
        }
    }
    if ($method === 'GET' && preg_match('#^/notes/(' . ID_PATTERN . ')/status$#', $path, $m)) {
        noteStatus($pdo, $m[1]);
    }
    if ($method === 'POST' && preg_match('#^/report/(' . ID_PATTERN . ')$#', $path, $m)) {
        reportNote($pdo, $config, $m[1]);
    }
    if (preg_match('#^/notes/(' . ID_PATTERN . ')/push$#', $path, $m)) {
        if ($method === 'POST') {
            registerPush($pdo, $m[1]);
        }
        if ($method === 'DELETE') {
            unregisterPush($pdo, $m[1]);
        }
    }

    notFound();
} catch (Throwable $e) {
    error_log('BurnPony API error: ' . $e->getMessage());
    jsonOut(500, ['error' => 'server_error']);
}
