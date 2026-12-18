# تشغيل بونص Azure خطوة بخطوة

بونص Azure مشروع منفصل خالص في فولدر `~/SOMRS-Azure-Bonus`، والريبو بتاعه على GitHub:
`https://github.com/AhmedDweadr/SOMRS-Azure-Bonus`. كل الأوامر هنا بتتشغّل من الفولدر ده:

```bash
cd ~/SOMRS-Azure-Bonus
```

> **ماتعرضش على الشاشة أبداً:** `~/.azure`، أو `~/somrs/.env` على الـ VM، أو لينك SAS لسه شغال في فيديو هيتنشر.

---

## 1) المتطلبات

| الحاجة | ليه | تتأكد منها إزاي |
|---|---|---|
| Azure CLI من الـ venv (2.94.1) | الـ `az` اللي جاي مع Kali بايظ | `which az` لازم يطلّع `~/.local/bin/az` |
| اشتراك Azure for Students | فيه الـ 100$ | `az account show --query name -o tsv` |
| `ssh` و `rsync` و `openssl` | النشر | موجودين على Kali |

لو `which az` طلّع `/usr/bin/az`، صلّح الـ PATH في الترمينال ده:

```bash
export PATH=$HOME/.local/bin:$PATH
# بيخلي الترمينال يستخدم الـ az اللي في الـ venv بدل اللي جاي مع Kali
```

---

## 2) تسجيل الدخول

```bash
az login --use-device-code
# بيطبع كود. افتح https://login.microsoft.com/device وحط الكود، واختار حساب الجامعة،
# واضغط Continue (مش Cancel). وفي الآخر اختار Azure for Students
```

> `az login` من غير `--use-device-code` بيفتح Brave برابط ناقص ويطلّع خطأ `client_id`. استخدم طريقة الكود.

---

## 3) ليه denmarkeast و Standard_B2s

```bash
az policy assignment list --query "[].parameters.listOfAllowedLocations.value" -o json
# الاشتراك بيسمح بـ 5 regions بس

az vm list-usage -l denmarkeast -o table
# الـ quota: 6 vCPU في الـ region، و4 للـ BS family
```

ألمانيا والنمسا وبلجيكا مافيهمش ولا size صغير من الـ B-series متاح لاشتراكنا. الدنمارك فيها `Standard_B2s`، يعني 2 vCPU و4 جيجا رام. وده كفاية للـ 5 containers: MySQL لوحده 360 ميجا، والـ containers كلهم مع بعض حوالي 485 ميجا.

---

## 4) بناء كل حاجة (مرة واحدة بس)

**الموارد معمولة فعلاً.** متشغّلش الخطوة دي تاني غير لو مسحتها بـ `cleanup.sh`.

```bash
LOCATION=denmarkeast SSH_CIDR=$(curl -s https://checkip.amazonaws.com)/32 scripts/azure/provision.sh
# بيعمل: resource group، و2 NSG، و VNet فيها subnet مفتوحة و subnet مقفولة، و public IP بدومين،
# و VM معاها ديسك 16 جيجا و managed identity، و storage account، و 2 containers، و 3 role assignments.
# وبيكتب الأسماء في scripts/azure/azure_resources.env
```

---

## 5) النشر

```bash
scripts/azure/deploy.sh
# بينسخ المشروع للـ VM، ويركّب الديسك على /data، ويسطّب Docker، ويشغّل الـ 5 containers،
# ويستنى لحد ما HTTPS يشتغل. آخر سطر: READY: https://somrs-aiu.denmarkeast.cloudapp.azure.com
```

الموقع: `https://somrs-aiu.denmarkeast.cloudapp.azure.com`

---

## 6) الديمو (بالترتيب ده في الفيديو)

**أ. الـ VM والديسك:**

```bash
source scripts/azure/azure_resources.env
# بيحمّل الـ IP وأسماء الموارد

ssh -i $KEY azureuser@$PUBLIC_IP 'df -h /data; sudo ls /data/uploads; sudo docker ps'
# الديسك متركّب على /data، والصور عليه، والـ 5 containers شغالين
```

**ب. الشبكة والـ NSG:**

```bash
for p in 80 3306 8080; do timeout 5 bash -c "</dev/tcp/$PUBLIC_IP/$p" 2>/dev/null && echo "$p open" || echo "$p closed"; done
# لازم التلاتة يطلعوا closed. المفتوح بس 443 للكل و22 لـ IP بتاعك

curl -s -o /dev/null -w '%{http_code}\n' https://$FQDN/api.php
# 404: الـ API الداخلي مقفول
```

**ج. الـ backup بالـ managed identity و RBAC:**

```bash
ssh -i $KEY azureuser@$PUBLIC_IP '~/somrs/scripts/azure/backup_to_blob.sh'
# بيرفع dump الداتابيز على container backups من غير أي مفتاح، والنتيجة HTTP 201.
# وبعدها بيجرّب يكتب في container files، والمفروض يترفض بـ HTTP 403 (least privilege)
```

**د. Blob و SAS:**

```bash
EXPIRE_MIN=1 WAIT_EXPIRY=1 scripts/azure/sas_demo.sh
# بيرفع ملف، ويعرض الملفات، وينزّله ويتأكد إنه زي الأصل.
# من غير SAS: 409. بالـ SAS: 200. محاولة كتابة بالـ SAS: 403 (للقراءة بس).
# بعد دقيقة: نفس اللينك يرجّع 403 لأنه انتهى
```

**هـ. الـ snapshot والاسترجاع (حوالي 3 دقايق):**

```bash
scripts/azure/snapshot_restore.sh
# 1. بيكتب ملف marker ويعدّ البلاغات
# 2. بيقفل الـ containers ويعمل snapshot للديسك
# 3. بيمسح الـ marker وكل البلاغات (فقدان داتا متعمّد)
# 4. بيعمل ديسك جديد من الـ snapshot ويركّبه مكان القديم
# 5. بيتأكد إن البلاغات والـ marker رجعوا. آخر سطر: RECOVERY OK
```

> السكريبت بيوقف الموقع حوالي دقيقة وهو بيبدّل الديسك. والديسك القديم بيفضل موجود ومفصول، ولو سبته بيتحسب عليه فلوس.

**و. RBAC من الـ CLI:**

```bash
az role assignment list --all --query "[?contains(scope,'somrs')].{role:roleDefinitionName, who:principalType, scope:scope}" -o table
# 3 صلاحيات: الـ VM على container backups بس، وإنت على container files بس، وإنت Delegator على الـ storage account
```

---

## 7) الـ screenshots المطلوبة

1. الموقع بالقفل في المتصفح، ومعاه بلاغ اتبعت.
2. الـ resource group `somrs-rg` في البورتال، وكل الموارد ظاهرة فيه.
3. صفحة الـ VM في البورتال: الـ size والـ image والـ region والـ IP والـ DNS.
4. الـ subnets في الـ VNet، وقواعد الـ inbound في `somrs-public-nsg`.
5. Disks في صفحة الـ VM، والديسك على LUN 0، وقايمة الـ Snapshots.
6. الترمينال بعد `snapshot_restore.sh`، وظاهر فيه `RECOVERY OK`.
7. صفحة Configuration بتاعة الـ storage account: secure transfer، و TLS 1.2، و shared key disabled.
8. الترمينال بعد `sas_demo.sh`، ومعاه لينك الـ SAS مفتوح في المتصفح.
9. Access control (IAM)، وبعدين Role assignments، في الـ storage account.
10. الترمينال بعد `backup_to_blob.sh`، وظاهر فيه 201 وبعدها 403.

---

## 8) لو حاجة باظت

| اللي ظهر | السبب | الحل |
|---|---|---|
| `No module named azure.mgmt.resource...` | بتستخدم `az` بتاع Kali | `export PATH=$HOME/.local/bin:$PATH` |
| `Please run 'az login'` | الـ login خلص | الخطوة 2 تاني |
| `AADSTS700171` | ضغطت Cancel | اعمل login تاني واضغط Continue |
| `ssh` بيعلّق | الـ IP بتاعك اتغير | حدّث قاعدة `Allow-SSH-Admin` في الـ NSG بالـ IP الجديد |
| backup بيرجّع 403 على backups | الـ role لسه ماوصلش | استنى 5 دقايق وجرّب تاني |
| الموقع مش بيفتح | الـ VM واقفة | `az vm start -g somrs-rg -n somrs-vm` |

لو الـ IP بتاعك اتغير:

```bash
az network nsg rule update -g somrs-rg --nsg-name somrs-public-nsg -n Allow-SSH-Admin \
  --source-address-prefixes $(curl -s https://checkip.amazonaws.com)/32
# بيحدّث قاعدة الـ SSH للـ IP الجديد بتاعك
```

---

## 9) التوفير والمسح (مهم)

الـ VM بتتحسب طول ما هي شغالة، حوالي 1$ في اليوم من رصيد الـ 100$. لو مش هتسجّل النهارده:

```bash
az vm deallocate -g somrs-rg -n somrs-vm
# بيوقف الـ VM ويوقف حساب الـ compute. الديسكات والـ IP بيفضلوا بيتحسبوا بمبلغ صغير

az vm start -g somrs-rg -n somrs-vm
# بيرجّعها تاني. الـ IP ثابت، فالدومين مش هيتغير
```

بعد ما تسجّل الفيديو والـ screenshots خالص:

```bash
scripts/azure/cleanup.sh
# بيعرض كل الموارد، ويطلب منك تكتب somrs-rg بإيدك، وبعدها يمسح الـ resource group كله.
# ماينفعش يترجع
```
