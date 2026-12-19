# SOMRS on Microsoft Azure: implementation and AWS comparison

CSE363 Cloud Computing · Azure bonus · Alamein International University · 18 December 2026

Live site during the demo: `https://somrs-aiu.denmarkeast.cloudapp.azure.com`

## 1. Goal and scope

SOMRS (Smart Organization Maintenance Reporting System) already runs on AWS: one EC2 instance with
five Docker containers (caddy, web, db, mcp, agent), MySQL on a separate EBS volume, photos in S3,
and an instance role instead of access keys. For this bonus we deployed the same application on
Azure with the Azure CLI only, then rebuilt each AWS concept with its Azure counterpart: VNet and
NSG, Managed Disk and snapshots, Blob Storage and SAS, and RBAC with a managed identity.

The application code did not change. `frontend/public/storage.php` already stores photos on local
disk when `S3_BUCKET` is empty, so on Azure the photos and the MySQL files both live on the managed
data disk. The only new Docker file is `compose.azure.yaml`, which bind-mounts `/data/mysql` and
`/data/uploads`. Everything else is in `scripts/azure/`.

![Architecture](architecture.svg)

## 2. Compute and application deployment

**Subscription constraints found first.** The Azure for Students subscription has an Azure Policy
assignment, *Allowed resource deployment regions*, that permits five regions only:
`germanywestcentral`, `austriaeast`, `belgiumcentral`, `denmarkeast` and `indiasouthcentral`.
The compute, network and storage resource providers were also `NotRegistered` on the new
subscription and had to be registered with `az provider register` before anything could be created.

**Region.** We listed the VM sizes each allowed region offers to this subscription
(`az vm list-skus`). Germany West Central, Austria East and Belgium Central offered no unrestricted
2-vCPU B-series or D-series size; Germany offered only D-series v7 sizes, and those were restricted.
Denmark East and India South Central both offered `Standard_B2s` without restrictions. We chose
**Denmark East**: it is the closer of the two to Egypt, and the regional quota (6 vCPUs in total,
4 for the BS family) is enough for one 2-vCPU VM.

**VM size.** `Standard_B2s`: 2 vCPUs and 4 GB RAM, burstable. Measured on the running VM
(`docker stats`): MySQL uses 360 MiB, the five containers together about 485 MiB, and the whole VM
1.2 GB including the OS and the page cache it can release. The free-tier `B1s` (1 GB) would leave
MySQL and the Docker builds no headroom. On AWS we used `t3.small` (2 GB). A burstable size fits a
workload that is idle most of the time and busy only during a demo.

**Operating system.** Ubuntu Server 24.04 LTS (`Canonical:ubuntu-24_04-lts:server:latest`): a
long-term-support image that Azure maintains, with `docker.io`, `docker-compose-v2` and
`docker-buildx` in its package repository. Login is SSH-key only (`--authentication-type ssh`); no
password is set.

**Deployment.** `scripts/azure/deploy.sh` copies the project with `rsync` and runs
`scripts/azure/vm_setup.sh` on the VM. That script mounts the data disk, installs Docker, writes
`.env` with random passwords, starts the five containers with
`docker compose -f compose.yaml -f compose.azure.yaml up -d --build`, creates the agent's API
tokens and waits until `https://<fqdn>/health.php` answers through Caddy. The public IP has a DNS
label (`somrs-aiu`), so Azure gives a stable name, `somrs-aiu.denmarkeast.cloudapp.azure.com`, and
Caddy obtained a Let's Encrypt certificate for it through the TLS-ALPN challenge on port 443
(issuer `Let's Encrypt YE1`, valid until 18 March 2027). We submitted a report with a photo from
the browser and received report ID 1.

**Observation: disk device names.** On the running VM the 16 GB data disk appeared as `/dev/sda`,
the 30 GB OS disk as `/dev/sdb` and the temporary resource disk as `/dev/sdc` mounted on `/mnt`.
A script that assumed `/dev/sdc` would have formatted the wrong disk. The AWS setup script finds
"the one disk that is not the root disk", but that rule fails on Azure because the temporary disk
is a second non-root disk. `vm_setup.sh` uses `/dev/disk/azure/scsi1/lun0`, the stable LUN-based
link that Azure's udev rules create, and `/etc/fstab` uses the filesystem UUID.

## 3. Networking and security

| Item | Value |
|---|---|
| VNet | `somrs-vnet`, 10.1.0.0/16 |
| Public subnet | `somrs-public`, 10.1.1.0/24, NSG `somrs-public-nsg`, holds the VM's NIC |
| Private subnet | `somrs-private`, 10.1.2.0/24, NSG `somrs-private-nsg`, `defaultOutboundAccess=false`, service endpoint `Microsoft.Storage` |
| NSG rule 100 | Allow TCP 443 from `Internet` |
| NSG rule 110 | Allow TCP 22 from the administrator's single IP (/32) |
| Everything else | Default rule `DenyAllInBound` (priority 65500) |
| Private NSG rule 4000 | Deny all from `Internet` |

From outside we checked that 443 answers, and that TCP connections to 80, 3306 and 8080 fail.
`/api.php` returns 404 (Caddy blocks it) and `/mcp` without a token returns 401. MySQL has no
published port in Docker, so even a mistaken NSG rule would not expose it.

The private subnet is intentionally empty. It is where a database tier would move if MySQL were
taken out of the VM (for example Azure Database for MySQL with VNet integration). We kept MySQL on
the VM to match the AWS design and the budget.

**VNet and NSG compared with VPC and Security Groups.**

- *Scope of the firewall.* An AWS security group attaches to network interfaces only. An NSG can
  attach to a subnet, a NIC or both. We attached it to the subnet, so any VM added later inherits
  the same rules.
- *Rule model.* Security groups contain only allow rules and have no order. NSG rules have a
  priority (100 to 4096) and can explicitly **deny**. Both are stateful: reply traffic is allowed
  automatically.
- *Default rules differ.* A new security group denies all inbound traffic. Every NSG has hidden
  defaults that allow inbound traffic from the whole VNet and from the Azure load balancer, so
  traffic between subnets is open unless you add a deny rule.
- *Public versus private.* On AWS a subnet becomes public only when its route table points to an
  internet gateway, which we created and attached ourselves. On Azure every subnet has a system
  route to the Internet by default, so "private" has to be made explicit:
  `--default-outbound-access false`, no public IPs and an NSG deny rule. The defaults are reversed.
- *Names.* Azure gave the public IP a free, stable DNS name. On AWS the EC2 public DNS name changes
  with the IP, which is why the AWS deployment uses DuckDNS.

## 4. Storage, persistence and recovery

**Managed disk.** `az vm create --data-disk-sizes-gb 16` created a 16 GB StandardSSD (E4) disk at
LUN 0. It is formatted ext4, mounted on `/data` and holds `/data/mysql` and `/data/uploads`. Host
caching is `ReadOnly`, because write caching on a database disk can lose recent writes if the host
fails. After the report was submitted, `/data/uploads` held the photo
(`e1f1f0ee98...af8.png`, 92 KB) owned by `www-data`.

**Snapshot and recovery** (`scripts/azure/snapshot_restore.sh`), run end to end:

1. Wrote `/data/recovery-marker.txt` and counted the reports: **1**.
2. Stopped the containers, so the copy is consistent, and ran
   `az snapshot create --incremental true`; then restarted the containers.
3. Simulated data loss: deleted the marker and ran `DELETE FROM reports` (count **0**).
4. `az disk create --source <snapshot>`, stopped the containers, unmounted `/data`, detached the
   damaged disk, attached the restored disk at LUN 0, mounted it, started the containers.
5. Checked: reports **1**, marker present, photo present, site healthy. Output: `RECOVERY OK`.

No change to `/etc/fstab` was needed, because the restored disk is a block copy and keeps the same
filesystem UUID. One finding from the first run: `az vm disk detach` takes the disk **name**, not
`--lun`. The script stopped at that line with `unrecognized arguments: --lun 0`, the site stayed
down until we finished the swap by hand, and we fixed the script before the second, complete run.

**Blob Storage.** The storage account is `StorageV2`, `Standard_LRS`, with `--https-only true`,
`--min-tls-version TLS1_2`, `--allow-blob-public-access false` and
`--allow-shared-key-access false`. With shared keys disabled, no account key can be used at all:
every request has to be signed by an Entra ID identity. There are two private containers:

- `backups`: the VM writes MySQL dumps here (`scripts/azure/backup_to_blob.sh`). The script gets a
  token from the Instance Metadata Service for the resource `https://storage.azure.com/` and does a
  REST `PUT` with it. The upload returned **201**.
- `files`: upload, list and download from the laptop with `az storage blob ... --auth-mode login`.
  The downloaded copy was byte-identical to the original.

**SAS.** `scripts/azure/sas_demo.sh` creates a *user delegation SAS*:
`az storage blob generate-sas --as-user --permissions r --https-only --expiry <now+N min>`.
Results:

| Request | HTTP |
|---|---|
| GET without SAS | 409 (`PublicAccessNotPermitted`) |
| GET with SAS | 200 |
| PUT with the same SAS | 403: the SAS allows read only |
| GET with the SAS after expiry (1-minute SAS) | 403 |

A user delegation SAS is signed with a key that Azure issues to an Entra ID identity for at most
seven days. Revoking that identity's role, or the delegation key, invalidates every SAS signed with
it. An account-key SAS can only be revoked by rotating the account key.

## 5. Identity, access management and Azure CLI

**Role assignments (least privilege).**

| Principal | Role | Scope |
|---|---|---|
| VM system-assigned managed identity | Storage Blob Data Contributor | container `backups` only |
| Administrator (user) | Storage Blob Data Contributor | container `files` only |
| Administrator (user) | Storage Blob Delegator | storage account |

The VM has no role at subscription or resource-group level; `az vm create` warned that it had
"no access" and we left it that way. To prove the scope works, `backup_to_blob.sh` tries to write
to the `files` container with the same token: Azure refused it with **403**.

Two findings came out of this part:

- *Control plane and data plane are separate.* Being Owner of the subscription does not let you
  read blobs. The administrator needed a data role (`Storage Blob Data ...`) to upload with
  `--auth-mode login`. The containers themselves were created with
  `az storage container-rm create`, a control-plane command that needs no data role.
- *Some actions exist only at account scope.* Creating a user delegation key
  (`generateUserDelegationKey`) is an action on the storage account, not on a container. A
  container-scoped role is not enough for it, so the Delegator role is assigned on the account,
  while read and write stay limited to one container.

**Azure CLI operations.** More than 25 commands across five services (Resource Manager, Network,
Compute, Storage and Authorization) are used in the scripts. Representative ones:

| Command | Service | Purpose |
|---|---|---|
| `az group create -n somrs-rg -l denmarkeast` | Resource Manager | One group for every resource: one place for cost, tags and deletion |
| `az network nsg rule create ... --source-address-prefixes <ip>/32 --destination-port-ranges 22` | Network | Restrict SSH to one administrator IP |
| `az network vnet subnet create ... --default-outbound-access false` | Network | Make the private subnet really private |
| `az vm create ... --assign-identity '[system]' --data-disk-sizes-gb 16` | Compute | VM with a managed identity and a data disk |
| `az snapshot create --source <disk> --incremental true` | Compute | Point-in-time copy of the data disk |
| `az disk create --source <snapshot>` + `az vm disk attach --lun 0` | Compute | Recover the disk |
| `az storage account create ... --allow-shared-key-access false` | Storage | Storage that accepts only identity-based access |
| `az storage blob upload/list/download --auth-mode login` | Storage | File operations with Entra ID, no keys |
| `az storage blob generate-sas --as-user --permissions r` | Storage | Temporary read-only link |
| `az role assignment create --scope .../containers/backups` | Authorization | Least-privilege access for the VM |
| `az group delete -n somrs-rg` | Resource Manager | Remove everything after the demo |

The full list with every flag is in `docs/azure/README.md` and the scripts themselves.

## 6. AWS and Azure compared from this implementation

| Area | AWS (main project) | Azure (this bonus) | What we observed |
|---|---|---|---|
| Compute | EC2 `t3.small`, AMI looked up from an SSM parameter | VM `Standard_B2s`, image by URN | Azure for Students limited both regions and sizes: B-series was missing in 3 of the 5 allowed regions. The Learner Lab limited AWS to `us-east-1` and certain instance types. Both need a size check before writing the script. |
| Disks | EBS volume, NVMe device names | Managed disk, LUN path; extra temporary disk | Azure's temporary disk broke the "one non-root disk" rule from the AWS script. The LUN path is the reliable identifier. |
| Network | VPC, IGW and route tables created by hand; SG on the ENI | VNet with built-in Internet route; NSG on the subnet | Opposite defaults: AWS is private until you add a route; Azure is reachable until you deny it. NSG deny rules and priorities give more control, and also more room for mistakes. |
| Storage | S3 bucket, presigned URLs, Block Public Access | Storage account, containers, SAS | S3 returns 403 for an anonymous request; Blob returned 409 `PublicAccessNotPermitted`. Disabling shared keys on Azure has no direct S3 equivalent: S3 has no account key to start with. |
| Snapshots | EBS snapshot to S3, restore by creating a volume | Incremental snapshot, restore by creating a disk | Nearly identical workflow. On Azure the restored disk kept the filesystem UUID, so `/etc/fstab` needed no change. |
| Identity | Learner Lab: fixed `LabRole`, we could not create IAM roles or policies | Managed identity and role assignments we created ourselves | Azure let us demonstrate real least privilege at container scope. On AWS we could only explain what a narrower policy would look like. |
| Instance credentials | IMDSv2 token, then role credentials | IMDS token per resource audience | Same address (169.254.169.254) and the same idea: no keys stored on the server. Azure returns one token per target service instead of general credentials. |
| Cleanup | Delete in dependency order (instance, volumes, SG, subnets, IGW, VPC, bucket) | `az group delete` | The resource group is the biggest practical difference in day-to-day administration. |
| CLI | AWS CLI v2, a single binary | `az` | The `azure-cli` package from the Kali repository failed on every Resource Manager command (`No module named azure.mgmt.resource.resources.v2024_11_01`). We installed the CLI with `pip` in a virtual environment (2.94.1). `az vm list-skus` took one to three minutes per region. |

**Pricing and resource management.** Retail prices from the Azure Retail Prices API for Denmark
East: a StandardSSD E4 disk (32 GB) is $2.40 per month, standard SSD snapshots are $0.145 per GB per
month (an incremental snapshot is billed only for used blocks), Hot LRS blob data is about $0.02 per
GB per month, and a static Standard public IP is about $0.006 per hour. The API lists no
`Standard_B2s` price for Denmark East; in Germany West Central it is $0.048 per hour for Linux.
Running everything for a month would cost roughly $35 (VM) + $4.80 (two E4 disks) + $4.40 (IP), or
about $45, paid from the $100 student credit. The demo used the resources for a few hours, so the
real cost is under $1. On AWS the Learner Lab stops the instance at the end of each session, which
saves money but changes the public IP every time. On Azure the VM keeps running and billing until
it is stopped or deleted, so `scripts/azure/cleanup.sh` deletes the whole resource group after the
demo. It first lists the resources and then asks you to type the group name.

**Ease of deployment and administration.** Azure needed fewer commands for the network: there is no
internet gateway and no route table to create, and `az vm create` creates the disk and the managed
identity in the same call. It also needed more checks before starting: the region policy, the
size availability, the quotas and the provider registration. The AWS Learner Lab handled those
for us and in exchange took IAM away. Azure CLI output carries many warnings, for example about
upcoming breaking changes to public IP zones and about Trusted Launch. Some of them deserve to be
acted on.

## 7. Limitations and what we would do next

- One VM is a single point of failure, the same as on AWS. The next step would be a VM Scale Set or
  two VMs behind a load balancer, and MySQL moved into the private subnet or onto a managed service.
- The storage account still accepts requests from any network that presents a valid identity or SAS.
  A storage firewall that allows only the VM subnet (the service endpoint is already in place) and
  the administrator's IP would close that.
- The VM was created without Trusted Launch (Secure Boot and vTPM). Azure suggested it, and
  `--security-type TrustedLaunch` would enable it.
- SSH is limited to one home IP. If the ISP changes it, the NSG rule has to be updated.
- On Azure no LLM key was configured, so the AI assistant page returns a clear error. The MCP
  endpoint still enforces tokens (401). The bonus is about the cloud services, not the agent.
- The two detached disks left by the recovery runs are still billed until `cleanup.sh` runs.

## Appendix: files

`compose.azure.yaml` · `scripts/azure/{provision,deploy,vm_setup,backup_to_blob,sas_demo,snapshot_restore,cleanup}.sh` ·
`docs/azure/README.md` (CLI reference, Mermaid diagram) · `docs/azure/architecture.svg`
