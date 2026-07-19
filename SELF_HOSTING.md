# Self-Hosting BurnPony

A complete deployment on Ubuntu 24, Apache, PHP 8.3, and MySQL/MariaDB.
Adjust paths for other layouts. The App Store app talks to any server
running this code: Settings > Server accepts a custom base URL.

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

## 3. Files

    sudo mkdir -p /var/www/burnpony
    sudo cp -r server/* /var/www/burnpony/
    sudo mkdir -p /var/www/burnpony/cache
    sudo cp server/config.example.php /var/www/burnpony/config.php
    sudo nano /var/www/burnpony/config.php   # db password, rate_limit_secret
    sudo chown -R www-data:www-data /var/www/burnpony
    sudo chmod 600 /var/www/burnpony/config.php

The web root is /var/www/burnpony/public. config.php sits one level above
it, outside anything the web server will ever serve.

## 4. Apache

server/apache/burnpony-le-ssl.conf is the production vhost: it routes
/n/{id} to the viewer, /api/ to the API router, sets the security headers,
and includes the strict CSP the viewer is designed for. Copy it, change the
ServerName, and point the certificate lines at your own (certbot --apache
is the easy path):

    sudo cp server/apache/burnpony-le-ssl.conf /etc/apache2/sites-available/
    sudo nano /etc/apache2/sites-available/burnpony-le-ssl.conf
    sudo a2ensite burnpony-le-ssl
    sudo systemctl reload apache2

## 5. The sweeper

Expiry is enforced at read time regardless, but the sweeper deletes expired
rows and orphaned push registrations so the database stays small:

    sudo crontab -e
      */10 * * * * php /var/www/burnpony/cron/sweep.php

## 6. Smoke test

    curl -s -H 'Content-Type: application/json' \
      -d '{"ciphertext":"{\"v\":1,\"pw\":false,\"salt\":\"AAAAAAAAAAAAAAAAAAAAAA==\",\"nonce\":\"AAAAAAAAAAAAAAAA\",\"ct\":\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\"}","expires_in":600}' \
      https://YOUR-HOST/api/notes

A JSON response with id, management_token, and expires_at means the stack
is alive. Create a real note from the app pointed at your host and open its
link to prove the viewer.

## 7. Read-receipt push (optional, both halves independent)

Without either config file, receipts silently do nothing and everything
else works.

APNs (iOS): get an APNs auth key (.p8) from your Apple developer account,
copy server/apns_config.example.php to /var/www/burnpony/apns_config.php,
fill in the key path, key ID, team ID, and your app's bundle ID, chmod 600
both files. The same key serves production and sandbox; the registration's
sandbox flag picks the gateway per device.

FCM (Android): create a Firebase service account with the
firebase.messaging scope, save its JSON outside the web root, copy
server/fcm_config.example.php to /var/www/burnpony/fcm_config.php, fill in
the paths and project ID, then verify the whole chain mints a real token:

    sudo php scripts/setup_fcm.sh

## 8. Verifying the viewer you serve

    python3 scripts/assemble_viewer.py --verify

confirms server/public/viewer.html is byte-identical to what the auditable
parts in web/ and shared/ produce. Your users can View Source on any note
page and diff against this repository.

## 9. Abuse reports

Recipients can file reports from the note page. Review them from the
server:

    php /var/www/burnpony/admin/review_reports.php list

The tool shows reported note IDs, reasons, and timestamps, and can burn a
reported note. Reports never consume views and never expose plaintext;
there is no plaintext to expose.
