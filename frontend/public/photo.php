<?php
require 'db.php';
require 'storage.php';
session_start();
if (empty($_SESSION['staff'])) { http_response_code(403); exit('Forbidden'); }
$s = db()->prepare('SELECT photo_file FROM reports WHERE id=?'); $s->execute([(int)($_GET['id'] ?? 0)]);
$f = $s->fetchColumn();
if (!$f || !preg_match('/^[a-f0-9]{32}\.(jpg|png)$/', $f)) { http_response_code(404); exit; }
if ($url = photo_presigned_url($f)) { header('Location: ' . $url, true, 302); exit; }
if (!is_file("/var/www/uploads/$f")) { http_response_code(404); exit; }
header('Content-Type: ' . (str_ends_with($f, '.png') ? 'image/png' : 'image/jpeg'));
header('X-Content-Type-Options: nosniff');
readfile("/var/www/uploads/$f");
