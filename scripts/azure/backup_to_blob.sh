#!/usr/bin/env bash
# Run ON the Azure VM: mysqldump of the somrs DB -> Blob container "backups".
# No keys anywhere: the VM's system-assigned managed identity gets a short-lived token from the
# Instance Metadata Service (the Azure version of the EC2 role + IMDS used on AWS).
# Then it proves least privilege: writing to the "files" container must be refused (403).
# Usage: scripts/azure/backup_to_blob.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
SA=$(grep '^AZURE_STORAGE_ACCOUNT=' .env | cut -d= -f2)
[ -n "$SA" ] || { echo "ERROR: AZURE_STORAGE_ACCOUNT missing in .env"; exit 1; }
BASE="https://$SA.blob.core.windows.net"

TOKEN=$(curl -sf -H Metadata:true --noproxy '*' \
  "http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F" \
  | python3 -c 'import sys, json; print(json.load(sys.stdin)["access_token"])')
put_blob() {   # <file> <url> -> HTTP status
  curl -s -o /dev/null -w '%{http_code}' -X PUT --data-binary @"$1" \
    -H "Authorization: Bearer $TOKEN" -H "x-ms-version: 2021-08-06" -H "x-ms-blob-type: BlockBlob" "$2"
}

F=/tmp/somrs-$(date +%F-%H%M%S).sql
trap 'rm -f "$F"' EXIT
sudo docker exec somrs-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot --single-transaction --routines somrs' > "$F"
CODE=$(put_blob "$F" "$BASE/backups/$(basename "$F")")
[ "$CODE" = 201 ] || { echo "ERROR: upload returned HTTP $CODE (role assignment may need a few minutes)"; exit 1; }
echo "BACKUP OK: backups/$(basename "$F") ($(stat -c %s "$F") bytes), HTTP 201"

CODE=$(put_blob "$F" "$BASE/files/should-not-exist.sql")
if [ "$CODE" = 403 ]; then echo "LEAST PRIVILEGE OK: write to container 'files' refused (HTTP 403)"
else echo "WARNING: write to 'files' returned HTTP $CODE, expected 403"; exit 1; fi
