#!/usr/bin/env bash
# Run ON the Azure VM (scripts/azure/deploy.sh does this for you). Safe to run again.
# 1) mounts the managed data disk (LUN 0) on /data   2) installs Docker and Compose from Ubuntu
# 3) creates .env with random passwords             4) builds and starts the 5 containers
# 5) applies schema changes and creates the agent's API tokens
# Usage: scripts/azure/vm_setup.sh <fqdn> <storage-account>
# The Azure counterpart of scripts/server_setup.sh (Amazon Linux, EBS, S3). That script is left as is.
set -euo pipefail
FQDN=${1:?usage: scripts/azure/vm_setup.sh <fqdn> <storage-account>}
SA=${2:?usage: scripts/azure/vm_setup.sh <fqdn> <storage-account>}
[[ "$FQDN" =~ ^[a-z0-9.-]+$ ]] || { echo "ERROR: bad fqdn '$FQDN'"; exit 1; }
[[ "$SA" =~ ^[a-z0-9]{3,24}$ ]] || { echo "ERROR: bad storage account '$SA'"; exit 1; }
cd "$(dirname "$0")/../.."

echo "== Data disk on /data"
# Azure's udev rules give every data disk a stable name by LUN. The temporary resource disk
# (/dev/sdb on most sizes) is never used: it is wiped when the VM is moved or resized.
D=/dev/disk/azure/scsi1/lun0
for _ in $(seq 1 30); do [ -e "$D" ] && break; sleep 2; done
[ -e "$D" ] || { echo "ERROR: no data disk at LUN 0"; exit 1; }
D=$(readlink -f "$D")
if ! mountpoint -q /data; then
  # Format only a blank disk: no filesystem signature and no partitions.
  if [ -z "$(sudo wipefs -n "$D")" ] && [ "$(lsblk -no NAME "$D" | wc -l)" -eq 1 ]; then sudo mkfs.ext4 -q -L somrsdata "$D"; fi
  UUID=$(sudo blkid -s UUID -o value "$D")
  sudo mkdir -p /data
  sudo sed -i '\| /data |d' /etc/fstab
  echo "UUID=$UUID /data ext4 defaults,nofail 0 2" | sudo tee -a /etc/fstab >/dev/null
  sudo mount /data
fi
mountpoint -q /data || { echo "ERROR: /data is not mounted"; exit 1; }
sudo mkdir -p /data/mysql /data/uploads
sudo chown 33:33 /data/uploads     # www-data inside the web container

echo "== Docker"
if ! command -v docker >/dev/null || ! sudo docker compose version >/dev/null 2>&1; then
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq docker.io docker-compose-v2 docker-buildx >/dev/null
fi
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"

echo "== Settings"
if [ ! -f .env ]; then
  umask 077
  cat > .env <<EOT
MYSQL_ROOT_PASSWORD=$(openssl rand -hex 16)
MYSQL_DATABASE=somrs
MYSQL_USER=somrs_user
MYSQL_PASSWORD=$(openssl rand -hex 16)
STAFF_PASSWORD=$(openssl rand -hex 6)
S3_BUCKET=
EOT
  echo "created .env (read the staff password with: grep STAFF ~/somrs/.env)"
else
  echo ".env already exists, kept"
fi
setenv() { grep -q "^$1=" .env || echo "$1=$2" >> .env; }
setenv HTTP_PORT 80
setenv HTTPS_PORT 443
setenv SITE_ADDRESS "$FQDN"
setenv AZURE_STORAGE_ACCOUNT "$SA"
setenv LLM_BASE_URL ""
setenv LLM_MODEL ""
setenv LLM_API_KEY ""
sed -i "s|^SITE_ADDRESS=.*|SITE_ADDRESS=$FQDN|; s|^AZURE_STORAGE_ACCOUNT=.*|AZURE_STORAGE_ACCOUNT=$SA|" .env

echo "== Containers"
C="sudo docker compose -f compose.yaml -f compose.azure.yaml"
$C up -d --build
healthy() { [ "$(sudo docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ]; }
for _ in $(seq 1 60); do healthy somrs-web && break; sleep 5; done
healthy somrs-web || { echo "ERROR: site did not become healthy"; sudo docker ps -a; exit 1; }
echo "SITE OK"

echo "== Schema and agent tokens"
DOCKER="sudo docker" scripts/migrate.sh
NEW=0
agent_token() {   # <ENV_NAME> <principal> <role>   (same logic as scripts/server_setup.sh)
  grep -q "^$1=[a-f0-9]\{64\}$" .env && return 0
  DOCKER="sudo docker" scripts/token.sh revoke "$2" >/dev/null
  local t; t=$(DOCKER="sudo docker" scripts/token.sh create "$2" "$3" | tail -1)
  [[ "$t" =~ ^[a-f0-9]{64}$ ]] || { echo "ERROR: could not create the $2 token"; exit 1; }
  sed -i "/^$1=/d" .env; echo "$1=$t" >> .env; NEW=1
}
agent_token AGENT_READONLY_TOKEN agent-readonly readonly
agent_token AGENT_STAFF_TOKEN agent-staff staff
grep -q '^AGENT_SHARED_SECRET=.' .env || { sed -i '/^AGENT_SHARED_SECRET=/d' .env; echo "AGENT_SHARED_SECRET=$(openssl rand -hex 32)" >> .env; NEW=1; }
if [ "$NEW" = 1 ]; then $C up -d web agent >/dev/null; fi
for _ in $(seq 1 30); do healthy somrs-mcp && healthy somrs-agent && break; sleep 4; done
healthy somrs-mcp && healthy somrs-agent || { echo "ERROR: mcp or agent not healthy"; sudo docker ps -a; exit 1; }

echo "== HTTPS"
for _ in $(seq 1 36); do
  [ "$(curl -s -m 5 --resolve "$FQDN:443:127.0.0.1" "https://$FQDN/health.php" || true)" = ok ] && break; sleep 5
done
[ "$(curl -s -m 5 --resolve "$FQDN:443:127.0.0.1" "https://$FQDN/health.php" || true)" = ok ] || {
  echo "ERROR: https://$FQDN has no valid certificate yet. Port 443 must be open in the NSG."
  sudo docker logs --tail 15 somrs-caddy; exit 1; }
echo "HTTPS OK: https://$FQDN"
grep -q '^LLM_API_KEY=.' .env || echo "NOTE: no LLM key: the AI assistant page answers with an error; the rest of the site works."
echo "ALL OK"
