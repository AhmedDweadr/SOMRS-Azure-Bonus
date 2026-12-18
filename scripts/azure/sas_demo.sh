#!/usr/bin/env bash
# Run on YOUR computer: Blob upload, list, download, and secure temporary access with a SAS.
# Uses your Entra ID login (--auth-mode login): the account has shared keys disabled, so this is a
# USER DELEGATION SAS, signed with a key Azure issues for your identity, not with an account key.
# Usage: scripts/azure/sas_demo.sh [file]       (default: a small text file it creates)
#        EXPIRE_MIN=1 WAIT_EXPIRY=1 scripts/azure/sas_demo.sh   also shows the link dying
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/azure/azure_resources.env
SA=$STORAGE_ACCOUNT
EXPIRE_MIN=${EXPIRE_MIN:-15}
SRC=${1:-}
if [ -z "$SRC" ]; then SRC=$(mktemp -d)/somrs-sas-demo.txt; echo "SOMRS Azure SAS demo $(date -u +%FT%TZ)" > "$SRC"; fi
NAME=$(basename "$SRC")
A=(--account-name "$SA" --container-name files --auth-mode login)

echo "== Upload $NAME"
az storage blob upload "${A[@]}" --name "$NAME" --file "$SRC" --overwrite -o none
echo "== List"
az storage blob list "${A[@]}" --query '[].{name:name, size:properties.contentLength, modified:properties.lastModified}' -o table
echo "== Download"
OUT=$(mktemp)
az storage blob download "${A[@]}" --name "$NAME" --file "$OUT" -o none
cmp -s "$SRC" "$OUT" && echo "downloaded copy is identical" || { echo "ERROR: downloaded copy differs"; exit 1; }
rm -f "$OUT"

URL="https://$SA.blob.core.windows.net/files/$NAME"
echo "== Anonymous request (no SAS)"
echo "HTTP $(curl -s -o /dev/null -w '%{http_code}' "$URL")  (expected 401/403/409: the container is private)"

echo "== User delegation SAS: read only, HTTPS only, valid $EXPIRE_MIN minute(s)"
EXPIRY=$(date -u -d "+$EXPIRE_MIN minutes" '+%Y-%m-%dT%H:%MZ')
SAS=$(az storage blob generate-sas "${A[@]}" --name "$NAME" --permissions r --expiry "$EXPIRY" \
  --https-only --as-user -o tsv)
echo "HTTP $(curl -s -o /dev/null -w '%{http_code}' "$URL?$SAS")  GET with SAS (expected 200)"
echo "HTTP $(curl -s -o /dev/null -w '%{http_code}' -X PUT -H 'x-ms-blob-type: BlockBlob' --data 'x' "$URL?$SAS")  PUT with the same SAS (expected 403: read only)"
echo "SAS link (expires $EXPIRY UTC), open it in a browser for the demo:"
echo "$URL?$SAS"

if [ "${WAIT_EXPIRY:-0}" = 1 ]; then
  SECS=$(( $(date -u -d "$EXPIRY" +%s) - $(date -u +%s) + 30 ))
  echo "== Waiting ${SECS}s for the SAS to expire"
  sleep "$SECS"
  echo "HTTP $(curl -s -o /dev/null -w '%{http_code}' "$URL?$SAS")  GET with expired SAS (expected 403)"
fi
