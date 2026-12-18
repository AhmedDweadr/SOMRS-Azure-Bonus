<?php
// JSON API used by the MCP server. Every request needs "Authorization: Bearer <token>".
// The token decides who the caller is (principal) and what it may do (role):
//   staff    read every report, create reports, change status
//   reporter read and create only its own reports (reports.submitted_by = principal)
//   readonly read every report, change nothing
// Authorization is checked here, per record, so no client can widen it.
require 'db.php';

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');

$action = is_string($_GET['action'] ?? null) ? $_GET['action'] : '';
$who = null;

function out(int $code, array $body): never {
    global $action, $who;
    // Audit line: action, caller and result. Never the token or the request body.
    error_log(json_encode(['event' => 'api_call', 'action' => mb_substr($action, 0, 40),
        'principal' => $who['principal'] ?? null, 'role' => $who['role'] ?? null, 'status' => $code]));
    http_response_code($code);
    echo json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}
function fail(int $code, string $msg): never { out($code, ['error' => $msg]); }

function bearer_token(): ?string {
    $h = $_SERVER['HTTP_AUTHORIZATION'] ?? (function_exists('apache_request_headers') ? (array_change_key_case(apache_request_headers())['authorization'] ?? '') : '');
    return preg_match('/^Bearer ([a-f0-9]{64})$/', trim((string)$h), $m) ? $m[1] : null;
}
function require_role(array $roles): void {
    global $who;
    if (!in_array($who['role'], $roles, true)) fail(403, 'This token is not allowed to do that.');
}
function json_body(): array {
    $raw = file_get_contents('php://input', false, null, 0, 20001);
    if ($raw === false || strlen($raw) > 20000) fail(413, 'Body too large.');
    $b = json_decode($raw, true);
    if (!is_array($b)) fail(400, 'Body must be a JSON object.');
    return $b;
}
function str_field(array $b, string $k): string { return is_string($b[$k] ?? null) ? trim($b[$k]) : ''; }
function report_id(mixed $v): int {
    if (!is_numeric($v) || (int)$v < 1 || (int)$v != $v) fail(400, 'report_id must be a positive integer.');
    return (int)$v;
}
// A reporter sees only its own reports. Unknown and not-yours look the same (404), so IDs cannot be probed.
function load_report(int $id): array {
    global $who;
    $st = db()->prepare('SELECT id,title,description,location,category,status,created_at,submitted_by,photo_file IS NOT NULL AS has_photo FROM reports WHERE id=?');
    $st->execute([$id]); $r = $st->fetch();
    if (!$r || ($who['role'] === 'reporter' && $r['submitted_by'] !== $who['principal'])) fail(404, "No report #$id that this token can see.");
    $r['id'] = (int)$r['id']; $r['has_photo'] = (bool)$r['has_photo'];
    return $r;
}

try {
    $token = bearer_token();
    if (!$token) { header('WWW-Authenticate: Bearer'); fail(401, 'Missing or malformed bearer token.'); }
    $st = db()->prepare('SELECT principal, role FROM api_tokens WHERE token_hash=? AND revoked_at IS NULL');
    $st->execute([hash('sha256', $token)]);
    $who = $st->fetch() ?: null;
    if (!$who) { header('WWW-Authenticate: Bearer error="invalid_token"'); fail(401, 'Invalid or revoked token.'); }

    $method = $_SERVER['REQUEST_METHOD'];
    $need = ['whoami' => 'GET', 'list_reports' => 'GET', 'get_report' => 'GET', 'create_report' => 'POST', 'update_status' => 'POST'];
    if (!isset($need[$action])) fail(404, 'Unknown action.');
    if ($method !== $need[$action]) fail(405, "Use $need[$action] for $action.");

    switch ($action) {
    case 'whoami':
        out(200, ['principal' => $who['principal'], 'role' => $who['role']]);

    case 'list_reports':
        $sql = 'SELECT id,title,LEFT(description,200) AS description_excerpt,location,category,status,created_at FROM reports WHERE 1';
        $p = [];
        $status = $_GET['status'] ?? ''; $cat = $_GET['category'] ?? ''; $q = $_GET['q'] ?? ''; $limit = $_GET['limit'] ?? '20';
        if (!is_string($status) || !is_string($cat) || !is_string($q) || !is_string($limit)) fail(400, 'Bad query parameters.');
        if ($status !== '') { if (!in_array($status, STATUSES, true)) fail(400, 'status must be one of: ' . implode(', ', STATUSES)); $sql .= ' AND status=?'; $p[] = $status; }
        if ($cat !== '') { if (!in_array($cat, CATEGORIES, true)) fail(400, 'category must be one of: ' . implode(', ', CATEGORIES)); $sql .= ' AND category=?'; $p[] = $cat; }
        if ($q !== '') {
            if (mb_strlen($q) > 100) fail(400, 'q is at most 100 characters.');
            $like = '%' . addcslashes($q, '%_\\') . '%';
            $sql .= ' AND (title LIKE ? OR description LIKE ? OR location LIKE ?)'; array_push($p, $like, $like, $like);
        }
        if (!ctype_digit($limit) || (int)$limit < 1 || (int)$limit > 50) fail(400, 'limit must be 1-50.');
        if ($who['role'] === 'reporter') { $sql .= ' AND submitted_by=?'; $p[] = $who['principal']; }
        $st = db()->prepare($sql . ' ORDER BY id DESC LIMIT ' . (int)$limit); $st->execute($p);
        $rows = array_map(fn($r) => ['id' => (int)$r['id']] + $r, $st->fetchAll());
        out(200, ['count' => count($rows), 'reports' => $rows]);

    case 'get_report':
        $r = load_report(report_id($_GET['id'] ?? null));
        $h = db()->prepare('SELECT status, changed_at FROM status_history WHERE report_id=? ORDER BY id'); $h->execute([$r['id']]);
        $r['history'] = $h->fetchAll();
        if ($who['role'] === 'reporter') unset($r['submitted_by']);
        out(200, $r);

    case 'create_report':
        require_role(['staff', 'reporter']);
        $b = json_body();
        $title = str_field($b, 'title'); $desc = str_field($b, 'description'); $loc = str_field($b, 'location'); $cat = str_field($b, 'category');
        if ($errors = validate_report_fields($title, $desc, $loc, $cat)) fail(400, implode(' ', $errors));
        $id = insert_report($title, $desc, $loc, $cat, null, $who['principal']);
        out(201, ['id' => $id, 'status' => 'Pending']);

    case 'update_status':
        require_role(['staff']);
        $b = json_body();
        $id = report_id($b['report_id'] ?? null);
        $status = str_field($b, 'status');
        if (!in_array($status, STATUSES, true)) fail(400, 'status must be one of: ' . implode(', ', STATUSES));
        if (!set_report_status($id, $status)) fail(404, "No report #$id.");
        out(200, ['id' => $id, 'status' => $status]);
    }
} catch (Throwable $t) {
    error_log('api error: ' . get_class($t) . ': ' . $t->getMessage());
    fail(500, 'Internal error.');
}
