<?php

//
// BurnPony abuse report review, CLI only. Run over ssh as any user that can
// read config.php via sudo, e.g.:
//   sudo php /var/www/burnpony/admin/review_reports.php list
//
// Commands:
//   list              unreviewed reports with note status
//   show <report_id>  full detail of one report
//   burn <note_id>    destroy the reported note's ciphertext immediately
//   dismiss <report_id>  mark a report reviewed without action
//

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}

$config = require dirname(__DIR__) . '/config.php';
$pdo = new PDO($config['db_dsn'], $config['db_user'], $config['db_pass'], [
    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
    PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
]);

$command = $argv[1] ?? 'list';
$arg = $argv[2] ?? null;

switch ($command) {
    case 'list':
        $rows = $pdo->query(
            'SELECT r.id, r.note_id, r.created_at, LEFT(COALESCE(r.reason, ""), 60) AS reason,
                    (n.id IS NOT NULL) AS note_exists,
                    (n.ciphertext IS NULL) AS note_burned
             FROM abuse_reports r
             LEFT JOIN notes n ON n.id = r.note_id
             WHERE r.reviewed = 0
             ORDER BY r.created_at ASC'
        )->fetchAll();
        if ($rows === []) {
            echo "No unreviewed reports.\n";
            break;
        }
        printf("%-6s %-24s %-20s %-8s %s\n", 'ID', 'NOTE', 'REPORTED (UTC)', 'STATE', 'REASON');
        foreach ($rows as $r) {
            $state = !$r['note_exists'] ? 'gone' : ((int) $r['note_burned'] === 1 ? 'burned' : 'ACTIVE');
            printf("%-6d %-24s %-20s %-8s %s\n", $r['id'], $r['note_id'], $r['created_at'], $state, $r['reason']);
        }
        break;

    case 'show':
        if ($arg === null) {
            fwrite(STDERR, "usage: review_reports.php show <report_id>\n");
            exit(1);
        }
        $stmt = $pdo->prepare(
            'SELECT r.*, (n.id IS NOT NULL) AS note_exists, (n.ciphertext IS NULL) AS note_burned,
                    n.created_at AS note_created, n.expires_at, n.views_allowed, n.views_used
             FROM abuse_reports r LEFT JOIN notes n ON n.id = r.note_id WHERE r.id = :id'
        );
        $stmt->execute([':id' => (int) $arg]);
        $r = $stmt->fetch();
        if ($r === false) {
            echo "No such report.\n";
            exit(1);
        }
        foreach ($r as $k => $v) {
            printf("%-16s %s\n", $k, $v ?? 'null');
        }
        break;

    case 'burn':
        if ($arg === null || !preg_match('/^[A-Za-z0-9_-]{22}$/', $arg)) {
            fwrite(STDERR, "usage: review_reports.php burn <note_id>\n");
            exit(1);
        }
        $stmt = $pdo->prepare(
            'UPDATE notes SET ciphertext = NULL, burned_at = UTC_TIMESTAMP()
             WHERE id = :id AND ciphertext IS NOT NULL'
        );
        $stmt->execute([':id' => $arg]);
        $burned = $stmt->rowCount();
        $stmt = $pdo->prepare('UPDATE abuse_reports SET reviewed = 1 WHERE note_id = :id');
        $stmt->execute([':id' => $arg]);
        echo $burned > 0 ? "Note burned; its reports marked reviewed.\n" : "Note already gone; reports marked reviewed.\n";
        break;

    case 'dismiss':
        if ($arg === null) {
            fwrite(STDERR, "usage: review_reports.php dismiss <report_id>\n");
            exit(1);
        }
        $stmt = $pdo->prepare('UPDATE abuse_reports SET reviewed = 1 WHERE id = :id');
        $stmt->execute([':id' => (int) $arg]);
        echo $stmt->rowCount() > 0 ? "Report dismissed.\n" : "No such report.\n";
        break;

    default:
        fwrite(STDERR, "commands: list | show <report_id> | burn <note_id> | dismiss <report_id>\n");
        exit(1);
}
