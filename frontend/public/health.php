<?php
require 'db.php';
try { db()->query('SELECT 1'); echo 'ok'; }
catch (Throwable $t) { http_response_code(500); echo 'db error'; }
