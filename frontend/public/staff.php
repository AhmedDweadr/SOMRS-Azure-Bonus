<?php
require 'db.php';
session_start();
if (isset($_GET['logout'])) { session_destroy(); header('Location: staff.php'); exit; }
$err = null;
if (isset($_POST['password'])) {
    if (hash_equals((string)getenv('STAFF_PASSWORD'), $_POST['password'])) { $_SESSION['staff'] = true; session_regenerate_id(true); header('Location: staff.php'); exit; }
    $err = 'Wrong password.';
}
if (empty($_SESSION['staff'])) {
    header_html('Staff login'); ?>
<h1>Staff login</h1><?php if ($err): ?><div class="card err"><?= e($err) ?></div><?php endif; ?>
<form method="post" class="card inline"><input type="password" name="password" placeholder="Staff password" required><button class="btn">Login</button></form>
<?php footer_html(); exit; }

if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['report_id'], $_POST['status']) && in_array($_POST['status'], STATUSES, true)) {
    set_report_status((int)$_POST['report_id'], $_POST['status']);
    header('Location: staff.php?' . http_build_query(array_filter(['fs'=>$_POST['fs']??'','fc'=>$_POST['fc']??'']))); exit;
}
$fs = $_GET['fs'] ?? ''; $fc = $_GET['fc'] ?? '';
$sql = 'SELECT * FROM reports WHERE 1'; $p = [];
if (in_array($fs, STATUSES, true)) { $sql .= ' AND status=?'; $p[] = $fs; }
if (in_array($fc, CATEGORIES, true)) { $sql .= ' AND category=?'; $p[] = $fc; }
$st = db()->prepare($sql . ' ORDER BY id DESC'); $st->execute($p); $rows = $st->fetchAll();
header_html('Staff dashboard'); ?>
<h1>Staff dashboard <a class="muted small" href="assistant.php">AI assistant</a> <a class="muted small" href="?logout=1">logout</a></h1>
<form method="get" class="card inline">
<select name="fs"><option value="">All statuses</option><?php foreach (STATUSES as $s): ?><option <?= $fs===$s?'selected':'' ?>><?= e($s) ?></option><?php endforeach; ?></select>
<select name="fc"><option value="">All categories</option><?php foreach (CATEGORIES as $c): ?><option <?= $fc===$c?'selected':'' ?>><?= e($c) ?></option><?php endforeach; ?></select>
<button class="btn">Filter</button></form>
<?php foreach ($rows as $r): ?>
<div class="card"><h2>#<?= $r['id'] ?> – <?= e($r['title']) ?> <span class="badge s<?= str_replace(' ','',e($r['status'])) ?>"><?= e($r['status']) ?></span></h2>
<p><?= nl2br(e($r['description'])) ?></p>
<p class="muted"><?= e($r['location']) ?> · <?= e($r['category']) ?> · <?= e($r['created_at']) ?></p>
<?php if ($r['photo_file']): ?><p><a href="photo.php?id=<?= $r['id'] ?>" target="_blank"><img class="thumb" src="photo.php?id=<?= $r['id'] ?>" alt="photo"></a></p><?php endif; ?>
<form method="post" class="inline"><input type="hidden" name="report_id" value="<?= $r['id'] ?>"><input type="hidden" name="fs" value="<?= e($fs) ?>"><input type="hidden" name="fc" value="<?= e($fc) ?>">
<select name="status"><?php foreach (STATUSES as $s): ?><option <?= $r['status']===$s?'selected':'' ?>><?= e($s) ?></option><?php endforeach; ?></select><button class="btn">Update</button></form></div>
<?php endforeach; if (!$rows) echo '<p class="muted">No reports.</p>'; footer_html();
