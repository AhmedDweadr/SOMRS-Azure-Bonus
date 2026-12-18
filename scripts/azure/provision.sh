#!/usr/bin/env bash
# SOMRS Azure bonus: build every Azure resource from scratch with the Azure CLI.
# Run on YOUR computer after `az login`.
# Usage: LOCATION=<region> SSH_CIDR=<your-ip>/32 scripts/azure/provision.sh
#   optional: RG (default somrs-rg)  VM_SIZE (default Standard_B2s)  DNS_LABEL (default somrs-aiu)
# Writes the resource names to scripts/azure/azure_resources.env (git-ignored).
set -euo pipefail
cd "$(dirname "$0")/../.."
LOCATION=${LOCATION:?set LOCATION, e.g. LOCATION=uaenorth (must be allowed by your subscription)}
SSH_CIDR=${SSH_CIDR:?set SSH_CIDR to your public IP, e.g. SSH_CIDR=\$(curl -s https://checkip.amazonaws.com)/32}
[[ "$SSH_CIDR" =~ ^[0-9.]+/32$ ]] || { echo "ERROR: SSH_CIDR must be one IPv4 address /32"; exit 1; }
RG=${RG:-somrs-rg}
VM_SIZE=${VM_SIZE:-Standard_B2s}
DNS_LABEL=${DNS_LABEL:-somrs-aiu}
VM=somrs-vm
KEY=${KEY:-$HOME/.ssh/somrs_azure}
OUT=scripts/azure/azure_resources.env
SUB=$(az account show --query id -o tsv)
TAGS="project=somrs course=cse363"

[ -f "$KEY" ] || { echo "== SSH key $KEY"; ssh-keygen -t ed25519 -N "" -f "$KEY" -C somrs-azure >/dev/null; }

echo "== Resource group $RG in $LOCATION"
az group create -n "$RG" -l "$LOCATION" --tags $TAGS -o none

echo "== Network security groups"
# Public subnet: HTTPS from anywhere, SSH only from one admin IP. Everything else inbound from the
# Internet hits the default DenyAllInBound rule (priority 65500).
az network nsg create -g "$RG" -n somrs-public-nsg -o none
az network nsg rule create -g "$RG" --nsg-name somrs-public-nsg -n Allow-HTTPS --priority 100 \
  --direction Inbound --access Allow --protocol Tcp --source-address-prefixes Internet \
  --destination-port-ranges 443 --description "Public HTTPS (Caddy)" -o none
az network nsg rule create -g "$RG" --nsg-name somrs-public-nsg -n Allow-SSH-Admin --priority 110 \
  --direction Inbound --access Allow --protocol Tcp --source-address-prefixes "$SSH_CIDR" \
  --destination-port-ranges 22 --description "SSH from the admin IP only" -o none
# Private subnet: no allow rule from the Internet at all; only traffic from inside the VNet.
az network nsg create -g "$RG" -n somrs-private-nsg -o none
az network nsg rule create -g "$RG" --nsg-name somrs-private-nsg -n Deny-Internet-Inbound --priority 4000 \
  --direction Inbound --access Deny --protocol '*' --source-address-prefixes Internet \
  --destination-port-ranges '*' --description "Private tier: never reachable from the Internet" -o none

echo "== Virtual network 10.1.0.0/16 with a public and a private subnet"
az network vnet create -g "$RG" -n somrs-vnet --address-prefixes 10.1.0.0/16 \
  --subnet-name somrs-public --subnet-prefixes 10.1.1.0/24 --network-security-group somrs-public-nsg -o none
# The private subnet gets no public IPs and its outbound default access is disabled, so a resource
# placed there has no route to the Internet (like the AWS private subnet with no IGW route).
az network vnet subnet create -g "$RG" --vnet-name somrs-vnet -n somrs-private --address-prefixes 10.1.2.0/24 \
  --network-security-group somrs-private-nsg --default-outbound-access false \
  --service-endpoints Microsoft.Storage -o none

echo "== Public IP with DNS name $DNS_LABEL"
az network public-ip create -g "$RG" -n somrs-ip --sku Standard --allocation-method Static \
  --dns-name "$DNS_LABEL" -o none
az network nic create -g "$RG" -n somrs-nic --vnet-name somrs-vnet --subnet somrs-public \
  --public-ip-address somrs-ip -o none

echo "== VM $VM ($VM_SIZE, Ubuntu 24.04 LTS) with a 16 GB managed data disk"
az vm create -g "$RG" -n "$VM" --image Canonical:ubuntu-24_04-lts:server:latest --size "$VM_SIZE" \
  --nics somrs-nic --admin-username azureuser --ssh-key-values "$KEY.pub" --authentication-type ssh \
  --os-disk-size-gb 30 --storage-sku StandardSSD_LRS \
  --data-disk-sizes-gb 16 --data-disk-caching ReadOnly \
  --assign-identity '[system]' --tags $TAGS -o none
DATA_DISK_ID=$(az vm show -g "$RG" -n "$VM" --query 'storageProfile.dataDisks[?lun==`0`].managedDisk.id | [0]' -o tsv)
VM_PRINCIPAL=$(az vm show -g "$RG" -n "$VM" --query identity.principalId -o tsv)

echo "== Storage account (HTTPS only, TLS 1.2, no public blobs, no shared keys)"
SA=${SA:-somrs$(openssl rand -hex 4)}
az storage account create -g "$RG" -n "$SA" -l "$LOCATION" --sku Standard_LRS --kind StorageV2 \
  --https-only true --min-tls-version TLS1_2 --allow-blob-public-access false \
  --allow-shared-key-access false --tags $TAGS -o none
SA_ID=$(az storage account show -g "$RG" -n "$SA" --query id -o tsv)
# Control-plane create, so no data-plane role is needed yet.
az storage container-rm create -g "$RG" --storage-account "$SA" -n backups --public-access off -o none
az storage container-rm create -g "$RG" --storage-account "$SA" -n files --public-access off -o none

echo "== RBAC (least privilege)"
ME=$(az ad signed-in-user show --query id -o tsv)
# The VM may write database dumps into the backups container only: no keys on the server.
az role assignment create --assignee-object-id "$VM_PRINCIPAL" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$SA_ID/blobServices/default/containers/backups" -o none
# You may read and write the files container only, and create user delegation keys for SAS.
# Get User Delegation Key is an account-level action, so the Delegator role must sit on the account.
az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
  --role "Storage Blob Data Contributor" --scope "$SA_ID/blobServices/default/containers/files" -o none
az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
  --role "Storage Blob Delegator" --scope "$SA_ID" -o none

PUBLIC_IP=$(az network public-ip show -g "$RG" -n somrs-ip --query ipAddress -o tsv)
FQDN=$(az network public-ip show -g "$RG" -n somrs-ip --query dnsSettings.fqdn -o tsv)
cat > "$OUT" <<EOF
SUBSCRIPTION=$SUB
RG=$RG
LOCATION=$LOCATION
VM=$VM
VM_SIZE=$VM_SIZE
PUBLIC_IP=$PUBLIC_IP
FQDN=$FQDN
DATA_DISK_ID=$DATA_DISK_ID
STORAGE_ACCOUNT=$SA
KEY=$KEY
SSH_CIDR=$SSH_CIDR
EOF
echo "DONE. Saved $OUT"
echo "VM: ssh -i $KEY azureuser@$PUBLIC_IP    site: https://$FQDN (after scripts/azure/deploy.sh)"
echo "Role assignments can take a few minutes to apply."
