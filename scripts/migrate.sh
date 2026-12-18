#!/usr/bin/env bash
# Bring an existing database up to the current schema. Safe to run again.
# db/init.sql runs only on an empty data volume, so a database created before the
# AI agent and MCP bonus needs these changes applied once.
# Runs wherever the somrs-db container runs (your computer or the EC2 instance).
# Usage: scripts/migrate.sh            (on EC2: DOCKER="sudo docker" scripts/migrate.sh)
set -euo pipefail
DOCKER=${DOCKER:-docker}
sql() { $DOCKER exec -i somrs-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -N "$MYSQL_DATABASE"'; }

HAS_COL=$(echo "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='reports' AND COLUMN_NAME='submitted_by';" | sql)
if [ "$HAS_COL" = 0 ]; then
  echo "ALTER TABLE reports ADD COLUMN submitted_by VARCHAR(64) NULL, ADD INDEX idx_reports_submitted_by (submitted_by);" | sql
  echo "added reports.submitted_by"
fi

sql <<'EOF'
CREATE TABLE IF NOT EXISTS api_tokens (
  id INT AUTO_INCREMENT PRIMARY KEY,
  token_hash CHAR(64) NOT NULL UNIQUE,
  principal VARCHAR(64) NOT NULL,
  role ENUM('staff','reporter','readonly') NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  revoked_at TIMESTAMP NULL
) ENGINE=InnoDB;
EOF
echo "schema up to date"
