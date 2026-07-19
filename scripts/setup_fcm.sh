#!/usr/bin/env bash
#
# BurnPony FCM setup. Run on the server with sudo:
#   sudo bash setup_fcm.sh /tmp/burnpony-11351-firebase-adminsdk-xxxx.json
#
# Installs the Firebase service-account key outside the docroot (0640
# www-data), writes fcm_config.php, and verifies that a Google OAuth access
# token can actually be minted before declaring success. Absent config =
# silent no-op; polling remains the receipt path.
#
set -euo pipefail

APP_ROOT="/var/www/burnpony"
KEY_DEST="${APP_ROOT}/fcm_service_account.json"
CONFIG_DEST="${APP_ROOT}/fcm_config.php"
CACHE_DIR="${APP_ROOT}/cache"

if [ "$#" -ne 1 ]; then
    echo "usage: sudo bash setup_fcm.sh /path/to/service-account.json" >&2
    exit 1
fi
SRC_KEY="$1"
if [ ! -f "${SRC_KEY}" ]; then
    echo "error: ${SRC_KEY} not found" >&2
    exit 1
fi

PROJECT_ID=$(php -r '$a=json_decode(file_get_contents($argv[1]),true); echo $a["project_id"] ?? "";' "${SRC_KEY}")
CLIENT_EMAIL=$(php -r '$a=json_decode(file_get_contents($argv[1]),true); echo $a["client_email"] ?? "";' "${SRC_KEY}")
if [ -z "${PROJECT_ID}" ] || [ -z "${CLIENT_EMAIL}" ]; then
    echo "error: ${SRC_KEY} is not a service-account key JSON (missing project_id/client_email)" >&2
    exit 1
fi
echo "service account: ${CLIENT_EMAIL} (project ${PROJECT_ID})"

install -o www-data -g www-data -m 0640 -v "${SRC_KEY}" "${KEY_DEST}"
install -o www-data -g www-data -m 0750 -d "${CACHE_DIR}"

cat > "${CONFIG_DEST}" <<PHP
<?php

return [
    'enabled' => true,
    'project_id' => '${PROJECT_ID}',
    'service_account_path' => '${KEY_DEST}',
    'cache_dir' => '${CACHE_DIR}',
    'token_endpoint' => null,
    'fcm_host' => null,
];
PHP
chown www-data:www-data "${CONFIG_DEST}"
chmod 0640 "${CONFIG_DEST}"
echo "wrote ${CONFIG_DEST}"

echo "verifying OAuth token mint against Google..."
VERIFY=$(sudo -u www-data php -r '
    require "/var/www/burnpony/lib/fcm.php";
    $cfg = fcmConfig();
    if (empty($cfg["enabled"])) { echo "FAIL config disabled"; exit(1); }
    @unlink(($cfg["cache_dir"] ?? "") . "/fcm_token.json");
    $tok = fcmAccessToken($cfg);
    echo $tok === null ? "FAIL could not mint access token" : "OK token minted (" . strlen($tok) . " chars)";
')
echo "${VERIFY}"
case "${VERIFY}" in
    OK*) echo "FCM setup complete." ;;
    *)   echo "FCM setup FAILED verification; fcm_config.php left in place for debugging." >&2; exit 1 ;;
esac
