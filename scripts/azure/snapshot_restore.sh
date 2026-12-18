#!/usr/bin/env bash
# Run on YOUR computer: prove the managed data disk can be recovered from a snapshot.
#  1. write a marker file on /data and count the reports
#  2. stop the containers (consistent copy) and snapshot the data disk
#  3. simulate data loss: delete the marker and every report
#  4. create a new disk from the snapshot and swap it in at LUN 0
#  5. check that the marker and every report came back
# The old (damaged) disk is left detached; its id is printed so you can delete it.
# Usage: scripts/azure/snapshot_restore.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/azure/azure_resources.env
O=(-i "$KEY" -o ConnectTimeout=15 -o LogLevel=ERROR)
vm() { ssh "${O[@]}" "azureuser@$PUBLIC_IP" "$@"; }
C="cd ~/somrs && sudo docker compose -f compose.yaml -f compose.azure.yaml"
COUNT_SQL="sudo docker exec somrs-db sh -c 'MYSQL_PWD=\$MYSQL_ROOT_PASSWORD mysql -uroot -N somrs -e \"SELECT COUNT(*) FROM reports\"'"
TS=$(date +%Y%m%d-%H%M%S)

echo "== 1. Marker and report count"
vm "echo 'written before snapshot $TS' | sudo tee /data/recovery-marker.txt >/dev/null"
BEFORE=$(vm "$COUNT_SQL")
echo "reports before: $BEFORE   marker: $(vm 'cat /data/recovery-marker.txt')"

echo "== 2. Snapshot $DATA_DISK_ID"
vm "$C stop >/dev/null && sync"
az snapshot create -g "$RG" -n "somrs-data-snap-$TS" --source "$DATA_DISK_ID" --incremental true \
  --sku Standard_LRS -o none
SNAP_ID=$(az snapshot show -g "$RG" -n "somrs-data-snap-$TS" --query id -o tsv)
vm "$C start >/dev/null"
echo "snapshot: somrs-data-snap-$TS"

echo "== 3. Simulated data loss"
for _ in $(seq 1 30); do [ "$(vm "sudo docker inspect -f '{{.State.Health.Status}}' somrs-db")" = healthy ] && break; sleep 3; done
vm "sudo rm -f /data/recovery-marker.txt"
vm "sudo docker exec somrs-db sh -c 'MYSQL_PWD=\$MYSQL_ROOT_PASSWORD mysql -uroot somrs -e \"DELETE FROM reports\"'"
echo "reports after loss: $(vm "$COUNT_SQL")   marker: $(vm 'cat /data/recovery-marker.txt 2>/dev/null || echo MISSING')"

echo "== 4. Restore: new disk from the snapshot, swapped in at LUN 0"
az disk create -g "$RG" -n "somrs-data-restored-$TS" --source "$SNAP_ID" --sku StandardSSD_LRS -o none
NEW_ID=$(az disk show -g "$RG" -n "somrs-data-restored-$TS" --query id -o tsv)
vm "$C stop >/dev/null && sudo umount /data"
az vm disk detach -g "$RG" --vm-name "$VM" --name "$(basename "$DATA_DISK_ID")" -o none
az vm disk attach -g "$RG" --vm-name "$VM" --disks "$NEW_ID" --lun 0 --caching ReadOnly -o none
# The restored disk is a block copy, so it keeps the same filesystem UUID and /etc/fstab still matches.
vm 'for i in $(seq 1 30); do [ -e /dev/disk/azure/scsi1/lun0 ] && break; sleep 2; done; sudo mount /data && mountpoint /data'
vm "$C start >/dev/null"
sed -i "s|^DATA_DISK_ID=.*|DATA_DISK_ID=$NEW_ID|" scripts/azure/azure_resources.env

echo "== 5. Check"
for _ in $(seq 1 30); do [ "$(vm "sudo docker inspect -f '{{.State.Health.Status}}' somrs-db")" = healthy ] && break; sleep 3; done
AFTER=$(vm "$COUNT_SQL")
MARK=$(vm 'cat /data/recovery-marker.txt 2>/dev/null || echo MISSING')
echo "reports after restore: $AFTER (before: $BEFORE)   marker: $MARK"
if [ "$AFTER" = "$BEFORE" ] && [ "$MARK" = "written before snapshot $TS" ]; then echo "RECOVERY OK"
else echo "RECOVERY FAILED"; exit 1; fi
echo "Old damaged disk (detached, still billed): $DATA_DISK_ID"
echo "Delete it with: az disk delete --ids '$DATA_DISK_ID' --yes"
