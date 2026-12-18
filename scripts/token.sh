#!/usr/bin/env bash
# Create or revoke API tokens for the MCP server. Runs where somrs-db runs.
# The token is printed once and only its SHA-256 is stored, so a lost token cannot be
# read back: revoke it and create a new one.
#
# Usage:
#   scripts/token.sh create <principal> <staff|reporter|readonly>
#   scripts/token.sh revoke <principal>        revokes every active token of that principal
#   scripts/token.sh revoke-all                revokes every active token (after restoring a backup)
#   scripts/token.sh list                      principals and roles, never tokens
# On EC2 prefix with DOCKER="sudo docker".
#
# principal: 3-64 characters of a-z, 0-9, dot, dash or underscore (e.g. ahmed, reporter-1, staff-agent).
set -euo pipefail
DOCKER=${DOCKER:-docker}
sql() { $DOCKER exec -i somrs-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -N "$MYSQL_DATABASE"'; }
usage() { sed -n '5,9p' "$0" | sed 's/^# //'; exit 1; }
valid_principal() { [[ "$1" =~ ^[a-z0-9._-]{3,64}$ ]] || { echo "ERROR: principal must be 3-64 chars of a-z 0-9 . _ -"; exit 1; }; }

case "${1:-}" in
  create)
    P=${2:-}; R=${3:-}
    valid_principal "$P"
    [[ "$R" =~ ^(staff|reporter|readonly)$ ]] || { echo "ERROR: role must be staff, reporter or readonly"; exit 1; }
    T=$(openssl rand -hex 32)
    H=$(printf '%s' "$T" | sha256sum | cut -d' ' -f1)
    echo "INSERT INTO api_tokens (token_hash, principal, role) VALUES ('$H', '$P', '$R');" | sql
    echo "Token for $P ($R). It is shown only now: store it in an environment variable, never in a file in Git."
    echo "$T"
    ;;
  revoke)
    P=${2:-}; valid_principal "$P"
    N=$(echo "UPDATE api_tokens SET revoked_at=NOW() WHERE principal='$P' AND revoked_at IS NULL; SELECT ROW_COUNT();" | sql)
    echo "revoked $N token(s) of $P"
    ;;
  revoke-all)
    N=$(echo "UPDATE api_tokens SET revoked_at=NOW() WHERE revoked_at IS NULL; SELECT ROW_COUNT();" | sql)
    echo "revoked $N token(s)"
    ;;
  list)
    echo "SELECT principal, role, created_at, IF(revoked_at IS NULL,'active','revoked') FROM api_tokens ORDER BY id;" | sql
    ;;
  *) usage ;;
esac
