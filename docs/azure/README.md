# SOMRS on Microsoft Azure (bonus)

The same SOMRS application (5 containers: caddy, web, db, mcp, agent) deployed on Azure with the
Azure CLI only. Nothing in the application code changed: photos go to the managed disk because
`S3_BUCKET` is empty (`frontend/public/storage.php`), and `compose.azure.yaml` puts MySQL and the
photos on `/data`.

## Architecture

```mermaid
flowchart LR
  user([Browser]) -- "HTTPS 443" --> pip
  admin([Admin laptop<br/>one IP /32]) -- "SSH 22" --> pip
  admin -- "az CLI<br/>Entra ID login" --> arm[[Azure Resource Manager]]
  admin -- "user delegation SAS<br/>read-only, 15 min" --> files

  subgraph rg["Resource group somrs-rg"]
    subgraph vnet["VNet somrs-vnet 10.1.0.0/16"]
      subgraph pub["Subnet somrs-public 10.1.1.0/24<br/>NSG: 443 Internet, 22 admin IP, deny rest"]
        nic[NIC somrs-nic] --- vm
        subgraph vm["VM somrs-vm · Standard_B2s · Ubuntu 24.04"]
          caddy[caddy :443] --> web[web PHP]
          caddy --> mcp[mcp /mcp]
          web --> db[(MySQL)]
          agent[agent] --> mcp
          mcp --> web
        end
      end
      subgraph priv["Subnet somrs-private 10.1.2.0/24<br/>NSG: deny Internet · no default outbound"]
        reserved[reserved for a future DB tier]
      end
    end
    pip[Public IP somrs-ip<br/>Standard, static, DNS label] --- nic
    disk[(Managed disk 16 GB<br/>StandardSSD, LUN 0 → /data)] --- vm
    snap[(Incremental snapshot)] -. "az disk create" .-> disk2[(Restored disk)]
    disk -. "az snapshot create" .-> snap
    subgraph sa["Storage account · HTTPS only · TLS 1.2 · no shared keys · no public blobs"]
      backups[(container backups)]
      files[(container files)]
    end
    mi{{VM managed identity}} -- "Storage Blob Data Contributor<br/>scope: backups only" --> backups
    vm --- mi
  end
```

## Scripts (run in this order)

| Script | Where | What it does |
|---|---|---|
| `scripts/azure/provision.sh` | laptop | Resource group, NSGs, VNet and subnets, public IP, NIC, VM with data disk and managed identity, storage account, containers, role assignments |
| `scripts/azure/deploy.sh` | laptop | Copies the project to the VM and runs `vm_setup.sh` there |
| `scripts/azure/vm_setup.sh` | VM | Mounts the disk on `/data`, installs Docker, writes `.env`, starts the 5 containers, waits for HTTPS |
| `scripts/azure/backup_to_blob.sh` | VM | Dumps MySQL and uploads it to Blob with the managed identity, then proves it cannot write elsewhere |
| `scripts/azure/sas_demo.sh` | laptop | Upload, list, download, anonymous request refused, user delegation SAS works, SAS is read-only, SAS expires |
| `scripts/azure/snapshot_restore.sh` | laptop | Marker + snapshot, simulated data loss, restore from snapshot, check |
| `scripts/azure/cleanup.sh` | laptop | Deletes the whole resource group after confirmation |

## Azure CLI commands and their purpose

| Service | Command | Purpose |
|---|---|---|
| Resource Manager | `az group create` | One container for every resource, so cost tracking and cleanup are one operation |
| Networking | `az network nsg create` / `az network nsg rule create` | Firewall rules: 443 from Internet, 22 from one IP, private subnet denies Internet |
| Networking | `az network vnet create` / `az network vnet subnet create` | Address space 10.1.0.0/16, public subnet and private subnet without default outbound access |
| Networking | `az network public-ip create --dns-name` | Static public IP with a free DNS name, used for the Let's Encrypt certificate |
| Networking | `az network nic create` | Network interface in the public subnet with the public IP |
| Compute | `az vm create --assign-identity --data-disk-sizes-gb` | Ubuntu VM, SSH key only, system-assigned managed identity, 16 GB data disk at LUN 0 |
| Compute (disks) | `az snapshot create --incremental` | Point-in-time copy of the data disk (only changed blocks are billed) |
| Compute (disks) | `az disk create --source <snapshot>` | New disk from the snapshot |
| Compute (disks) | `az vm disk detach` / `az vm disk attach` | Swap the damaged disk for the restored one |
| Storage | `az storage account create --allow-shared-key-access false ...` | Storage account that accepts only Entra ID (RBAC) auth over HTTPS |
| Storage | `az storage container-rm create` | Private containers `backups` and `files` (control plane, needs no data role) |
| Storage | `az storage blob upload` / `list` / `download --auth-mode login` | File operations with your identity instead of an account key |
| Storage | `az storage blob generate-sas --as-user --permissions r --https-only` | Temporary read-only link signed by a user delegation key |
| IAM | `az role assignment create --scope .../containers/backups` | Least privilege: the VM can write backups only, into one container |
| IAM | `az role assignment create --role "Storage Blob Delegator" --scope <account>` | Lets you create user delegation keys, an account-level action |
| IAM | `az ad signed-in-user show` | Object id of the logged-in user, for the role assignment |
| Resource Manager | `az group delete` | Removes everything after the demo |

## Report

`Azure_Bonus_Report.md` is the source; rebuild the PDF with `python3 docs/azure/build_pdf.py`.

## Screenshots to take (deliverable)

1. Browser on `https://somrs-aiu.denmarkeast.cloudapp.azure.com` with the padlock, and a submitted report.
2. Portal: resource group `somrs-rg` with every resource listed.
3. Portal: VM overview (size, image, region, public IP, DNS name).
4. Portal: VNet subnets, and `somrs-public-nsg` inbound rules.
5. Portal: VM Disks blade (data disk at LUN 0) and the Snapshots list.
6. Terminal: `snapshot_restore.sh` ending in `RECOVERY OK`.
7. Portal: storage account Configuration (secure transfer, TLS 1.2, shared key disabled, public blob access disabled).
8. Terminal: `sas_demo.sh` (409 / 200 / 403 / expired 403) and the SAS link opened in the browser.
9. Portal: storage account → Access control (IAM) → Role assignments, and the `backups` container scope.
10. Terminal: `backup_to_blob.sh` (201 then 403).

Never show `~/somrs/.env` on the VM, a full SAS URL that is still valid in a published video, or `~/.azure`.

## Demo video outline (5–8 minutes)

| Minute | Show |
|---|---|
| 0:00 | Architecture diagram and why Denmark East / B2s (region policy, size availability) |
| 1:00 | Site over HTTPS, submit a report with a photo; NSG rules; `curl` to 80/3306 fails |
| 2:30 | `ssh` to the VM: `df -h /data`, `ls /data/uploads`, `docker ps` |
| 3:15 | `scripts/azure/snapshot_restore.sh` (takes about 3 minutes; start it, explain while it runs) |
| 5:00 | `scripts/azure/sas_demo.sh` with `EXPIRE_MIN=1 WAIT_EXPIRY=1` |
| 6:00 | Role assignments in the portal; `backup_to_blob.sh` shows 201 then 403 |
| 7:00 | One slide of the AWS vs Azure table; then `scripts/azure/cleanup.sh` (or say when it will run) |

## Cleanup

```bash
scripts/azure/cleanup.sh
```
