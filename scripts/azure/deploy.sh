#!/usr/bin/env bash
# Run on YOUR computer: copy the project to the Azure VM and start it.
# Usage: scripts/azure/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/azure/azure_resources.env
O=(-i "$KEY" -o ConnectTimeout=15 -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR)
H=azureuser@$PUBLIC_IP

for i in $(seq 1 20); do ssh "${O[@]}" "$H" true 2>/dev/null && break; [ "$i" = 20 ] && { echo "ERROR: cannot SSH to $PUBLIC_IP (is your IP still $SSH_CIDR in the NSG?)"; exit 1; }; sleep 6; done
rsync -az --exclude .env --exclude .git --exclude backups/ --exclude data/ --exclude docs/ \
  --exclude scripts/duckdns.env --exclude scripts/azure/azure_resources.env --exclude '*.pem' \
  --exclude __pycache__ -e "ssh ${O[*]}" ./ "$H:somrs/"
ssh "${O[@]}" "$H" "~/somrs/scripts/azure/vm_setup.sh '$FQDN' '$STORAGE_ACCOUNT'"
echo "READY: https://$FQDN"
