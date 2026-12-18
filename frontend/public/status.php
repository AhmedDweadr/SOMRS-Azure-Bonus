<?php
require 'db.php';
$id = (int)($_GET['id'] ?? 0); $r = null; $hist = [];
if ($id) {
    $s = db()->prepare('SELECT * FROM reports WHERE id=?'); $s->execute([$id]); $r = $s->fetch();
    if ($r) { $h = db()->prepare('SELECT status,changed_at FROM status_history WHERE report_id=? ORDER BY id'); $h->execute([$id]); $hist = $h->fetchAll(); }
}
header_html('Check status'); ?>
<h1>Check report status</h1>
<form method="get" class="card inline"><input name="id" type="number" min="1" placeholder="Report ID" value="<?= $id ?: '' ?>" required><button class="btn">Check</button></form>
<?php if ($id && !$r): ?><div class="card err">No report with ID #<?= $id ?>.</div><?php endif;
if ($r): ?>
<div class="card"><h2>#<?= $r['id'] ?> – <?= e($r['title']) ?></h2>
<p><span class="badge s<?= str_replace(' ','',e($r['status'])) ?>"><?= e($r['status']) ?></span></p>
<p><?= nl2br(e($r['description'])) ?></p>
<p class="muted"><?= e($r['location']) ?> · <?= e($r['category']) ?> · <?= e($r['created_at']) ?></p>
<h3>History</h3><ul><?php foreach ($hist as $x): ?><li><?= e($x['status']) ?> – <?= e($x['changed_at']) ?></li><?php endforeach; ?></ul></div>
<?php endif; footer_html();
