<?php
require 'db.php';
require 'storage.php';
$errors = []; $newId = null;
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $title = trim($_POST['title'] ?? ''); $desc = trim($_POST['description'] ?? '');
    $loc = trim($_POST['location'] ?? ''); $cat = $_POST['category'] ?? '';
    $errors = validate_report_fields($title, $desc, $loc, $cat);
    $photo = null;
    if (!empty($_FILES['photo']['name'])) {
        $f = $_FILES['photo'];
        if ($f['error'] !== UPLOAD_ERR_OK) $errors[] = 'Photo upload failed (max 5 MB).';
        elseif ($f['size'] > 5*1024*1024) $errors[] = 'Photo must be at most 5 MB.';
        else {
            $mime = (new finfo(FILEINFO_MIME_TYPE))->file($f['tmp_name']);
            $ext = ['image/jpeg'=>'jpg','image/png'=>'png'][$mime] ?? null;
            if (!$ext) $errors[] = 'Photo must be JPEG or PNG.';
            else { $photo = bin2hex(random_bytes(16)) . '.' . $ext; $photoMime = $mime; }
        }
    }
    if (!$errors) {
        if ($photo) {
            try { store_photo($_FILES['photo']['tmp_name'], $photo, $photoMime); }
            catch (Throwable $t) { error_log('photo store failed: ' . $t->getMessage()); $errors[] = 'Could not save the photo, please try again.'; $photo = null; }
        }
    }
    if (!$errors) $newId = insert_report($title, $desc, $loc, $cat, $photo);
}
header_html('Submit report');
if ($newId): ?>
<div class="card ok"><h2>Report submitted</h2>
<p>Your Report ID is <span class="big">#<?= $newId ?></span>. Keep it to check the status later.</p>
<a class="btn" href="status.php?id=<?= $newId ?>">Check status</a></div>
<?php else: ?>
<h1>Submit a maintenance report</h1>
<?php foreach ($errors as $er): ?><div class="card err"><?= e($er) ?></div><?php endforeach; ?>
<form method="post" enctype="multipart/form-data" class="card">
<label>Title<input name="title" maxlength="150" required value="<?= e($_POST['title'] ?? '') ?>"></label>
<label>Description<textarea name="description" rows="4" required><?= e($_POST['description'] ?? '') ?></textarea></label>
<label>Location<input name="location" maxlength="150" required value="<?= e($_POST['location'] ?? '') ?>"></label>
<label>Category<select name="category"><?php foreach (CATEGORIES as $c): ?><option><?= e($c) ?></option><?php endforeach; ?></select></label>
<label>Photo (optional, JPEG/PNG, max 5 MB)<input type="file" name="photo" accept="image/jpeg,image/png"></label>
<button class="btn" type="submit">Submit</button></form>
<?php endif; footer_html();
