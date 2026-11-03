# Self-Hosting BurnPony

A complete deployment on Ubuntu 24, Apache, PHP 8.3, and MySQL/MariaDB.
Adjust paths for other layouts. The apps talk to any server running this
code: Settings > Server accepts a custom base URL.

This is the relay: the notes API, the recipient page at /n/{id}, and the
optional read-receipt push. All three 2.0 note types work against it.
Split-key and double-bottom notes are built entirely on the sender's device
and opened entirely in the recipient's browser, so the server stores them
like any other ciphertext. Time-window notes are the one 2.0 feature the
server enforces (section 2). The burnpony.app website and its browser
composer at /compose are not part of this repository; on your own relay,
notes are created from the apps.

## 1. Packages

    sudo apt update
    sudo apt install apache2 php libapache2-mod-php php-mysql php-curl mysql-server
    sudo a2enmod rewrite ssl headers http2

## 2. Database

    sudo mysql
      CREATE DATABASE burnpony CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
      CREATE USER 'burnpony_app'@'localhost' IDENTIFIED BY 'choose-a-password';
      GRANT SELECT, INSERT, UPDATE, DELETE ON burnpony.* TO 'burnpony_app'@'localhost';
      exit
    sudo mysql burnpony < server/schema.sql
    sudo mysql burnpony < server/sql/fcm_registrations.sql
    sudo mysql burnpony < server/sql/note_schedules.sql

The app user gets data access only, no CREATE or ALTER, so every schema file
runs as the database admin (sudo mysql), never with the credentials in
config.php. Each file is CREATE TABLE IF NOT EXISTS and safe to re-run.

note_schedules holds the opening time of time-window notes. Only scheduled
notes get a row, and the API joins it on every create, fetch, and status
call. Before the window opens, a fetch returns the same 404 as a note that
never existed, and no view is used.

## 3. Files

    sudo mkdir -p /var/www/burnpony
    sudo cp -r server/* /var/www/burnpony/
    sudo mkdir -p /var/www/burnpony/cache
    sudo cp server/config.example.php /var/www/burnpony/config.php
    sudo nano /var/www/burnpony/config.php
    sudo chown -R www-data:www-data /var/www/burnpony
    sudo chmod 600 /var/www/burnpony/config.php

In config.php, set db_pass to the password from section 2 and
rate_limit_secret to a fresh random value (openssl rand -hex 32). The
remaining limits are the ones burnpony.app runs. Keep max_ciphertext_bytes
at 524288 or higher: 2.0 envelopes are larger than 1.x ones, and a
double-bottom note always carries three padded compartments.

The web root is /var/www/burnpony/public. config.php and the other config
files sit one level above it, outside anything the web server will ever
serve.

## 4. Apache

server/apache/burnpony-le-ssl.conf is a complete TLS vhost. It routes
/n/{id} to the viewer, /api/ to the API router, and /terms and /privacy to
their pages, and sends these headers on every response:

- Strict-Transport-Security, two years, including subdomains
- Content-Security-Policy: the viewer's own policy plus base-uri 'none',
  form-action 'none', and frame-ancestors 'none'
- X-Frame-Options: DENY, for browsers that predate frame-ancestors
- X-Content-Type-Options: nosniff
- Referrer-Policy: no-referrer

The viewer also carries its CSP as a meta tag, so a saved copy of the page
stays locked down. Only the header can forbid framing, which is why both
exist. The CSP header covers the whole vhost, so anything you add under
public/ must also work with default-src 'none'.

Routing lives in the vhost and AllowOverride is None, so .htaccess files
are ignored. Copy it, change ServerName and ServerAlias, and point the
certificate lines at your own (certbot --apache is the easy path, and its
port 80 vhost redirects to HTTPS):

    sudo cp server/apache/burnpony-le-ssl.conf /etc/apache2/sites-available/
    sudo nano /etc/apache2/sites-available/burnpony-le-ssl.conf
    sudo a2ensite burnpony-le-ssl
    sudo apachectl configtest
    sudo systemctl reload apache2

The two RewriteCond lines and the RewriteRule after them redirect
burnpony.com and the www names to burnpony.app. Delete them, or rewrite
them for your own domains.

## 5. The sweeper

Expiry is enforced at read time regardless, but the sweeper deletes expired
notes, stale rate-limit rows, abuse reports older than 30 days, and any
receipt, push registration, or schedule row whose note is gone, so the
database stays small:

    sudo crontab -e
      */10 * * * * php /var/www/burnpony/cron/sweep.php

Run it by hand to see what a pass removes:

    sudo -u www-data php /var/www/burnpony/cron/sweep.php -v

## 6. Smoke test

    curl -s -H 'Content-Type: application/json' \
      -d '{"ciphertext":"{\"v\":1,\"pw\":false,\"salt\":\"AAAAAAAAAAAAAAAAAAAAAA==\",\"nonce\":\"AAAAAAAAAAAAAAAA\",\"ct\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\"}","expires_in":600}' \
      https://YOUR-HOST/api/notes

A JSON response with id, management_token, expires_at, and available_at
(null here) means the stack is alive. Add "available_in":120 to the body to
test the time window: the response carries the opening time, and fetching
/api/notes/{id} returns 404 until it passes. A 500 on every call after an
upgrade usually means note_schedules is missing.

Create a real note from the app pointed at your host and open its link to
prove the viewer.

    curl -sI https://YOUR-HOST/n/AAAAAAAAAAAAAAAAAAAAAA

shows the headers from section 4.

## 7. Read-receipt push (optional, both halves independent)

Without either config file, receipts silently do nothing and everything
else works. The apps fall back to polling the note's status.

APNs (iOS): get an APNs auth key (.p8) from your Apple developer account,
copy server/apns_config.example.php to /var/www/burnpony/apns_config.php,
fill in the key path, key ID, team ID, and your app's bundle ID, chmod 600
both files. The same key serves production and sandbox; the registration's
sandbox flag picks the gateway per device.

FCM (Android): create a Firebase service account with the
firebase.messaging scope and download its key JSON, then:

    sudo bash scripts/setup_fcm.sh /path/to/service-account.json

The script installs the key at /var/www/burnpony/fcm_service_account.json
(0640, www-data), writes fcm_config.php for you, and only reports success
after it has minted a real OAuth token from Google. Its paths assume
/var/www/burnpony; edit APP_ROOT at the top if yours differs.
server/fcm_config.example.php documents the same settings for a manual
setup.

## 8. Verifying the viewer you serve

    python3 scripts/assemble_viewer.py --verify

confirms server/public/viewer.html is byte-identical to what the auditable
parts in web/ and shared/ produce. shared/burnpony_crypto.js holds both the
1.x decryption and the 2.0 split-key and double-bottom code, and
shared/burnpony_v2_vectors.json holds the frozen 2.0 test vectors. Your
users can View Source on any note page and diff against this repository.

## 9. Abuse reports

Recipients can file reports from the note page. Review them from the
server:

    sudo php /var/www/burnpony/admin/review_reports.php list

The tool shows reported note IDs, reasons, and timestamps, and can show,
dismiss, or burn. Reports never consume views and never expose plaintext;
there is no plaintext to expose.

## Upgrading from 1.x

Order matters, because the 2.0 API reads note_schedules on every request:

1. Run server/sql/note_schedules.sql as the database admin.
2. Raise max_ciphertext_bytes in config.php to at least 524288.
3. Copy the new server/ files over the old ones, keeping your config files.
4. Run the sweeper once with -v (section 5) to confirm it sees the new
   table.

Existing notes keep working: 1.x envelopes open in the 2.0 viewer unchanged.

## Upgrading to 2.0.1

Copy server/public/viewer.html over the old one. It adds instant open: the
apps can mark a link (the i flag, see PROTOCOL.md section 1) so the viewer
opens the note on load instead of showing the confirm screen. Nothing else on
the server changes. Until you update, your viewer ignores the flag and shows
the confirm screen as before, so instant-open links still work, just with the
extra click. server/public/privacy.html also gained the saved-copies wording.
