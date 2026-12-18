#!/usr/bin/env bash
# Run on YOUR computer after the demo: delete EVERY Azure resource of this bonus.
# Everything lives in one resource group, so deleting the group removes the VM, disks, snapshots,
# public IP, VNet, NSGs and the storage account (with its blobs). This cannot be undone.
# Usage: scripts/azure/cleanup.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/azure/azure_resources.env
echo "Resources in $RG:"
az resource list -g "$RG" --query '[].{type:type, name:name}' -o table
read -r -p "Type the resource group name ($RG) to delete all of it: " ANSWER
[ "$ANSWER" = "$RG" ] || { echo "Cancelled."; exit 1; }
az group delete -n "$RG" --yes
echo "Deleted $RG. Role assignments on deleted scopes are removed with them."
