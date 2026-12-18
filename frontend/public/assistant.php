<?php
// Staff-only page for the AI assistant. The assistant runs in the agent container and acts only
// through the MCP server. Without "allow changes" it gets a read-only token and read-only tools.
require 'db.php';
session_start();
if (empty($_SESSION['staff'])) { header('Location: staff.php'); exit; }
if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));

$msg = ''; $allow = false; $res = null; $err = null;
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $msg = trim((string)($_POST['message'] ?? ''));
    $allow = !empty($_POST['allow_changes']);
    if (!hash_equals($_SESSION['csrf'], (string)($_POST['csrf'] ?? ''))) $err = 'Session expired, please try again.';
    elseif ($msg === '' || mb_strlen($msg) > 2000) $err = 'Write a request of 1-2000 characters.';
    else {
        session_write_close();   // do not lock the staff session while the agent works (up to 2 minutes)
        $ctx = stream_context_create(['http' => ['method' => 'POST', 'timeout' => 130, 'ignore_errors' => true,
            'header' => "Content-Type: application/json\r\nX-Agent-Secret: " . getenv('AGENT_SHARED_SECRET') . "\r\n",
            'content' => json_encode(['message' => $msg, 'allow_changes' => $allow])]]);
        $raw = @file_get_contents(getenv('AGENT_URL') ?: 'http://agent:8000/chat', false, $ctx);
        $data = is_string($raw) ? json_decode($raw, true) : null;
        if (!is_array($data)) $err = 'The assistant is not reachable. The rest of SOMRS still works.';
        elseif (isset($data['error'])) $err = (string)$data['error'];
        else $res = $data;
    }
}
header_html('Assistant'); ?>
<h1>Maintenance assistant <a class="muted small" href="staff.php">back to dashboard</a></h1>
<?php if ($err): ?><div class="card err"><?= e($err) ?></div><?php endif; ?>
<form method="post" class="card">
<input type="hidden" name="csrf" value="<?= e($_SESSION['csrf']) ?>">
<label>Request<textarea name="message" rows="3" maxlength="2000" required placeholder="e.g. Find the pending plumbing reports in Building B and mark the oldest one In Progress."><?= e($msg) ?></textarea></label>
<label><input type="checkbox" name="allow_changes" value="1" <?= $allow ? 'checked' : '' ?>> Allow changes (create reports, update status)</label>
<button class="btn" type="submit">Ask</button></form>
<?php if ($res): ?>
<div class="card ok"><h2>Answer</h2><p><?= nl2br(e($res['answer'] ?? '')) ?></p></div>
<div class="card"><h3>Tool calls through MCP (<?= count($res['steps'] ?? []) ?>)</h3>
<p class="muted small">Tools discovered from the MCP server for this request: <?= e(implode(', ', $res['tools_offered'] ?? [])) ?></p>
<ol><?php foreach ($res['steps'] ?? [] as $s): ?>
<li><strong><?= e($s['tool'] ?? '') ?></strong> <code><?= e(json_encode($s['arguments'] ?? [], JSON_UNESCAPED_UNICODE)) ?></code>
<?= !empty($s['ok']) ? '' : '<span class="badge sPending">error</span>' ?><br><span class="muted small"><?= e(mb_substr((string)($s['result'] ?? ''), 0, 300)) ?></span></li>
<?php endforeach; ?></ol></div>
<?php endif; footer_html();
