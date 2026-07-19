<?php

//
// BurnPony APNs sender. ES256 JWT auth against the APNs HTTP/2 API, same
// approach as the CarrierPony relay. Configuration lives in apns_config.php
// next to config.php; when that file is absent or disabled, every send is a
// silent no-op and the app's status polling remains the receipt path.
//
// The push payload is deliberately generic: the alert text never describes
// the note, and the only custom key is the server-assigned random note ID so
// the app can refresh the right row. Apple's servers carry no note metadata.
//

declare(strict_types=1);

function apnsConfig(): array
{
    $path = dirname(__DIR__) . '/apns_config.php';
    if (!is_file($path)) {
        return ['enabled' => false];
    }
    $cfg = require $path;
    if (!is_array($cfg) || empty($cfg['enabled'])) {
        return ['enabled' => false];
    }
    return $cfg;
}

function apnsB64Url(string $bin): string
{
    return rtrim(strtr(base64_encode($bin), '+/', '-_'), '=');
}

function apnsDerToJose(string $der): ?string
{
    $offset = 0;
    if (ord($der[$offset]) !== 0x30) {
        return null;
    }
    $offset += (ord($der[$offset + 1]) & 0x80) ? 2 + (ord($der[$offset + 1]) & 0x7F) : 2;

    $readInt = function (string $der, int &$offset): ?string {
        if (ord($der[$offset]) !== 0x02) {
            return null;
        }
        $len = ord($der[$offset + 1]);
        $value = substr($der, $offset + 2, $len);
        $offset += 2 + $len;
        $value = ltrim($value, "\x00");
        if (strlen($value) > 32) {
            return null;
        }
        return str_pad($value, 32, "\x00", STR_PAD_LEFT);
    };

    $r = $readInt($der, $offset);
    $s = $readInt($der, $offset);
    if ($r === null || $s === null) {
        return null;
    }
    return $r . $s;
}

function apnsJwt(array $cfg): ?string
{
    $cacheDir = $cfg['cache_dir'] ?? (dirname(__DIR__) . '/cache');
    $cacheFile = $cacheDir . '/apns_jwt.json';

    if (is_file($cacheFile)) {
        $cached = json_decode((string) file_get_contents($cacheFile), true);
        if (is_array($cached) && isset($cached['token'], $cached['iat'])
            && time() - (int) $cached['iat'] < 3000) {
            return $cached['token'];
        }
    }

    $keyPem = file_get_contents($cfg['key_path']);
    if ($keyPem === false) {
        return null;
    }
    $key = openssl_pkey_get_private($keyPem);
    if ($key === false) {
        return null;
    }

    $iat = time();
    $header = apnsB64Url(json_encode(['alg' => 'ES256', 'kid' => $cfg['key_id']]));
    $claims = apnsB64Url(json_encode(['iss' => $cfg['team_id'], 'iat' => $iat]));
    $signingInput = $header . '.' . $claims;

    if (!openssl_sign($signingInput, $der, $key, OPENSSL_ALGO_SHA256)) {
        return null;
    }
    $jose = apnsDerToJose($der);
    if ($jose === null) {
        return null;
    }
    $token = $signingInput . '.' . apnsB64Url($jose);

    if (!is_dir($cacheDir)) {
        @mkdir($cacheDir, 0750, true);
    }
    @file_put_contents($cacheFile, json_encode(['token' => $token, 'iat' => $iat]), LOCK_EX);

    return $token;
}

function apnsSend(string $deviceToken, bool $sandbox, string $noteId): bool
{
    $cfg = apnsConfig();
    if (empty($cfg['enabled'])) {
        return false;
    }
    $jwt = apnsJwt($cfg);
    if ($jwt === null) {
        return false;
    }

    $host = $sandbox
        ? ($cfg['sandbox_host'] ?? 'https://api.development.push.apple.com')
        : ($cfg['host'] ?? 'https://api.push.apple.com');

    $payload = json_encode([
        'aps' => [
            'alert' => ['title' => 'BurnPony', 'body' => 'A note was opened.'],
            'sound' => 'default',
            // Invites the notification service extension so a device-local
            // label can replace the generic body. The server still never
            // knows any label; only the note_id travels.
            'mutable-content' => 1,
        ],
        'note_id' => $noteId,
    ]);

    $ch = curl_init($host . '/3/device/' . $deviceToken);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => $payload,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_2TLS,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 3,
        CURLOPT_HTTPHEADER => [
            'authorization: bearer ' . $jwt,
            'apns-topic: ' . $cfg['topic'],
            'apns-push-type: alert',
            'apns-priority: 10',
            'apns-expiration: ' . (time() + 3600),
            'content-type: application/json',
        ],
    ]);
    $responseBody = curl_exec($ch);
    $status = (int) curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    $curlError = curl_error($ch);
    curl_close($ch);

    if ($status !== 200) {
        $detail = is_string($responseBody) && $responseBody !== '' ? trim($responseBody) : $curlError;
        error_log(sprintf(
            'BurnPony APNs send failed: status=%d host=%s token=%s... detail=%s',
            $status, $host, substr($deviceToken, 0, 8), $detail
        ));
    }

    return $status === 200;
}

function apnsNotifyNoteOpened(PDO $pdo, string $noteId): void
{
    $cfg = apnsConfig();
    if (empty($cfg['enabled'])) {
        return;
    }
    try {
        $stmt = $pdo->prepare('SELECT apns_token, sandbox FROM push_registrations WHERE note_id = :id');
        $stmt->execute([':id' => $noteId]);
        foreach ($stmt->fetchAll() as $row) {
            apnsSend($row['apns_token'], (int) $row['sandbox'] === 1, $noteId);
        }
    } catch (Throwable $e) {
        error_log('BurnPony APNs error: ' . $e->getMessage());
    }
}
