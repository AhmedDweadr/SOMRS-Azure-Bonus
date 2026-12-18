<?php
const CATEGORIES = ['Electrical','Plumbing','Air Conditioning','Furniture','Cleaning','Other'];
const STATUSES = ['Pending','In Progress','Resolved'];
function db(): PDO {
    static $pdo = null;
    if (!$pdo) {
        $dsn = 'mysql:host=' . getenv('DB_HOST') . ';dbname=' . getenv('DB_NAME') . ';charset=utf8mb4';
        $pdo = new PDO($dsn, getenv('DB_USER'), getenv('DB_PASS'), [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
    }
    return $pdo;
}
// Business rules shared by the web pages and api.php, so both validate the same way.
function validate_report_fields(string $title, string $desc, string $loc, string $cat): array {
    $errors = [];
    if ($title === '' || mb_strlen($title) > 150) $errors[] = 'Title is required (max 150 chars).';
    if ($desc === '' || mb_strlen($desc) > 5000) $errors[] = 'Description is required (max 5000 chars).';
    if ($loc === '' || mb_strlen($loc) > 150) $errors[] = 'Location is required (max 150 chars).';
    if (!in_array($cat, CATEGORIES, true)) $errors[] = 'Invalid category.';
    return $errors;
}
function insert_report(string $title, string $desc, string $loc, string $cat, ?string $photo, ?string $submittedBy = null): int {
    $pdo = db(); $pdo->beginTransaction();
    $pdo->prepare('INSERT INTO reports (title,description,location,category,photo_file,submitted_by) VALUES (?,?,?,?,?,?)')
        ->execute([$title,$desc,$loc,$cat,$photo,$submittedBy]);
    $id = (int)$pdo->lastInsertId();
    $pdo->prepare('INSERT INTO status_history (report_id,status) VALUES (?,?)')->execute([$id,'Pending']);
    $pdo->commit();
    return $id;
}
// Returns false when the report does not exist. The status must already be one of STATUSES.
function set_report_status(int $id, string $status): bool {
    $pdo = db(); $pdo->beginTransaction();
    $st = $pdo->prepare('SELECT id FROM reports WHERE id=? FOR UPDATE'); $st->execute([$id]);
    if (!$st->fetchColumn()) { $pdo->rollBack(); return false; }
    $pdo->prepare('UPDATE reports SET status=? WHERE id=?')->execute([$status, $id]);
    $pdo->prepare('INSERT INTO status_history (report_id,status) VALUES (?,?)')->execute([$id, $status]);
    $pdo->commit();
    return true;
}
function e($s): string { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); }
function header_html(string $title): void { ?>
<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= e($title) ?> – SOMRS</title><link rel="stylesheet" href="style.css"></head><body>
<nav><strong>SOMRS</strong><a href="index.php">Submit report</a><a href="status.php">Check status</a><a href="staff.php">Staff</a></nav>
<main>
<?php }
function footer_html(): void { echo "</main></body></html>"; }
