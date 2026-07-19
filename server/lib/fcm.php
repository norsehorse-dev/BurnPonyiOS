<?php

//
// BurnPony FCM sender. OAuth2 access-token auth against the FCM HTTP v1 API,
// following the JWT-caching pattern in lib/apns.php. Configuration lives in
// fcm_config.php next to config.php; when that file is absent or disabled,
// every send is a silent no-op and the app's status polling remains the
// receipt path.
//
// The push payload is deliberately generic, exactly like APNs: the alert text
// never describes the note, and the only custom key is the server-assigned
// random note ID so the app can refresh the right row. Google's servers carry
// no note metadata.
//

declare(strict_types=1);

function fcmConfig(): array
{
    $path = dirname(__DIR__) . '/fcm_config.php';
    if (!is_file($path)) {
        return ['enabled' => false];
    }
    $cfg = require $path;
    if (!is_array($cfg) || empty($cfg['enabled'])) {
        return ['enabled' => false];
    }
    return $cfg;
}

function fcmB64Url(string $bin): string
{
    return rtrim(strtr(base64_encode($bin), '+/', '-_'), '=');
}

function fcmServiceAccount(array $cfg): ?array
{
    $raw = @file_get_contents($cfg['service_account_path'] ?? '');
    if ($raw === false) {
        return null;
    }
    $account = json_decode($raw, true);
    if (!is_array($account)
        || empty($account['client_email'])
        || empty($account['private_key'])) {
        return null;
    }
    return $account;
}

//
// Mint (or reuse) a Google OAuth2 access token: RS256 JWT assertion signed
// with the service-account key, exchanged at the token endpoint for a bearer
// token valid one hour. Cached for ~55 minutes, same idea as apns_jwt.json.
//
function fcmAccessToken(array $cfg): ?string
{
    $cacheDir = $cfg['cache_dir'] ?? (dirname(__DIR__) . '/cache');
    $cacheFile = $cacheDir . '/fcm_token.json';

    if (is_file($cacheFile)) {
        $cached = json_decode((string) file_get_contents($cacheFile), true);
        if (is_array($cached) && isset($cached['token'], $cached['iat'])
            && time() - (int) $cached['iat'] < 3300) {
            return $cached['token'];
        }
    }

    $account = fcmServiceAccount($cfg);
    if ($account === null) {
        return null;
    }
    $key = openssl_pkey_get_private($account['private_key']);
    if ($key === false) {
        return null;
    }

    $tokenUri = $cfg['token_endpoint'] ?? ($account['token_uri'] ?? 'https://oauth2.googleapis.com/token');

    $iat = time();
    $header = fcmB64Url(json_encode(['alg' => 'RS256', 'typ' => 'JWT']));
    $claims = fcmB64Url(json_encode([
        'iss' => $account['client_email'],
        'scope' => 'https://www.googleapis.com/auth/firebase.messaging',
        'aud' => $tokenUri,
        'iat' => $iat,
        'exp' => $iat + 3600,
    ]));
    $signingInput = $header . '.' . $claims;

    if (!openssl_sign($signingInput, $signature, $key, OPENSSL_ALGO_SHA256)) {
        return null;
    }
    $assertion = $signingInput . '.' . fcmB64Url($signature);

    $ch = curl_init($tokenUri);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => http_build_query([
            'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
            'assertion' => $assertion,
        ]),
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 3,
        CURLOPT_HTTPHEADER => ['content-type: application/x-www-form-urlencoded'],
    ]);
    $response = curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);

    if ($status !== 200 || !is_string($response)) {
        return null;
    }
    $body = json_decode($response, true);
    if (!is_array($body) || empty($body['access_token'])) {
        return null;
    }
    $token = (string) $body['access_token'];

    if (!is_dir($cacheDir)) {
        @mkdir($cacheDir, 0750, true);
    }
    @file_put_contents($cacheFile, json_encode(['token' => $token, 'iat' => $iat]), LOCK_EX);

    return $token;
}

function fcmSend(string $fcmToken, string $noteId): bool
{
    $cfg = fcmConfig();
    if (empty($cfg['enabled'])) {
        return false;
    }
    $accessToken = fcmAccessToken($cfg);
    if ($accessToken === null) {
        return false;
    }

    $host = $cfg['fcm_host'] ?? 'https://fcm.googleapis.com';
    $projectId = $cfg['project_id'] ?? '';
    if ($projectId === '') {
        return false;
    }

    $payload = json_encode([
        'message' => [
            'token' => $fcmToken,
            'notification' => [
                'title' => 'BurnPony',
                'body' => 'A note was opened.',
            ],
            'data' => [
                'note_id' => $noteId,
            ],
            'android' => [
                'priority' => 'HIGH',
            ],
        ],
    ]);

    $ch = curl_init($host . '/v1/projects/' . rawurlencode($projectId) . '/messages:send');
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 3,
        CURLOPT_HTTPHEADER => [
            'authorization: Bearer ' . $accessToken,
            'content-type: application/json',
        ],
    ]);
    curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);

    return $status === 200;
}

//
// Post-commit fan-out for the FCM side, mirroring apnsNotifyNoteOpened.
// Error isolation is identical: a push failure must never delay or break
// note delivery.
//
function fcmNotifyNoteOpened(PDO $pdo, string $noteId): void
{
    $cfg = fcmConfig();
    if (empty($cfg['enabled'])) {
        return;
    }
    try {
        $stmt = $pdo->prepare('SELECT fcm_token FROM fcm_registrations WHERE note_id = :id');
        $stmt->execute([':id' => $noteId]);
        foreach ($stmt->fetchAll() as $row) {
            fcmSend($row['fcm_token'], $noteId);
        }
    } catch (Throwable $e) {
        error_log('BurnPony FCM error: ' . $e->getMessage());
    }
}
