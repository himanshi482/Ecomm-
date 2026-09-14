# ShopZy: web-01 + app-01 + private RDS MySQL deployment

This is the complete manual deployment procedure for the repository's current HTTP-only, three-tier configuration. It uses Ubuntu EC2 instances, Nginx on **web-01** (port 80), Gunicorn/Flask on **app-01** (port 8000), and a private RDS **MySQL** instance named **database-instance-01** (port 3306). The existing storefront, templates, routes, and static assets are preserved. Hostinger SMTP sends customer login and password-reset OTP using SSL on port 465.

```text
Browser -> HTTP :80 -> web-01 Nginx -> app-01 private IP :8000 -> private RDS MySQL :3306
                                                       -> smtp.hostinger.com :465
```

The scripts do not create AWS resources, change security groups, configure DNS, or install HTTPS. A public app EC2 can still use its private address for web-to-app traffic. RDS stays private.

## 1. Prepare AWS resources

In AWS Console select **us-east-1** and one VPC. Record its VPC ID and two EC2 subnets. Launch two Ubuntu EC2 instances in that VPC and attach your EC2 SSH key pair:

| Resource | AWS setting | Value to record |
| --- | --- | --- |
| web-01 | Ubuntu EC2, public IPv4 enabled | web public IP and security group |
| app-01 | Ubuntu EC2, public IPv4 enabled | app **private** IP and security group |
| database-instance-01 | RDS **MySQL**, same VPC, **Public access: No** | RDS endpoint, master username, master password |

For RDS, create a DB subnet group containing subnets in at least two Availability Zones. Create the MySQL instance using that subnet group and VPC. Select a master username/password you control. The **Initial database name** can be left blank: the app script creates `ecommerce_db`. Wait until RDS status is **Available** and copy its endpoint (hostname only, without `:3306`). This application uses MySQL, so choose the RDS MySQL engine, not Aurora unless you deliberately use an Aurora MySQL writer endpoint.

Required network paths:

| Source | Destination | TCP port |
| --- | --- | --- |
| Internet/browser | web-01 public IP | 80 |
| Your SSH client | web-01 and app-01 | 22 |
| web-01 | app-01 private IP | 8000 |
| app-01 | private RDS MySQL | 3306 |
| app-01 | smtp.hostinger.com | 465 |

Allow these paths with the relevant security groups and outbound rules. The deployment scripts never edit those rules. Keep **Public access: No** on RDS even if the EC2 instances are public. An Elastic IP on web-01 prevents its public IP changing after a stop/start. If using a hostname, point its DNS A record to that stable web IP; DNS is optional for public-IP access.

On a machine with AWS CLI credentials for the account, these read-only commands help identify the current instance addresses and RDS endpoint:

```bash
aws sts get-caller-identity --profile shopzy
aws ec2 describe-instances --region us-east-1 --profile shopzy \
  --filters "Name=tag:Name,Values=web-01,app-01" \
  --query "Reservations[].Instances[].[Tags[?Key=='Name']|[0].Value,InstanceId,State.Name,PublicIpAddress,PrivateIpAddress]" --output table
aws rds describe-db-instances --region us-east-1 --profile shopzy \
  --query "DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,Engine,Endpoint.Address,PubliclyAccessible]" --output table
```

Use the actual RDS identifier and endpoint shown by AWS; the friendly name `database-instance-01` does not change the hostname the app must use.

## 2. Clone on app-01

SSH to **app-01**. From Windows PowerShell, replace `APP_PUBLIC_IP` with its current public IP:

```powershell
ssh -i "C:\Users\mthen\Downloads\final-three-tier-spx-deployment-key.pem" ubuntu@APP_PUBLIC_IP
```

On the Ubuntu instance:

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git
cd ~/Shopzy_Ecommerce
git branch --show-current
```

The repository is private. Authenticate Git with an authorized GitHub account or a read-only deploy key. Do not paste a token into a shell command, repository file, or URL. If the repository is already cloned, run `cd ~/Shopzy_Ecommerce && git pull origin main` instead.

## 3. Install app-01 and initialize RDS

From the repository root on **app-01**:

```bash
sudo bash deploy/application_server.sh
```

At the prompts enter:

1. **RDS MySQL endpoint:** the private RDS endpoint hostname from AWS.
2. **Application DB username:** press Enter for `shopzy_app` unless you have a reason to choose another.
3. **RDS administrator username/password:** the RDS master credentials created in step 1. Password input is hidden.
4. **Configure Hostinger SMTP and create admin account now?:** choose `Y`. Enter the Hostinger mailbox password for `zohodesk@weltsphere.com` and a **separate** new ShopZy admin login password. Both inputs are hidden.

The script installs Python packages, downloads the RDS CA bundle, creates `ecommerce_db` and the limited app database user, imports `db.sql` only when the database has no tables, and verifies four required tables. It writes secrets to root-owned `/etc/shopzy/shopzy.env` (mode 600), starts `shopzy-web` and `shopzy-orders`, validates Hostinger SMTP SSL authentication on port 465, and creates/updates the ShopZy admin account. New HTTP-only installs set `SESSION_COOKIE_SECURE=false` automatically. The RDS master password is used at setup time and is not stored in the app environment file.

For an **existing** installation made before the HTTP-only fix, run:

```bash
sudo bash deploy/application_server.sh --http-only
```

If you skipped SMTP during setup, configure it later without importing the database again:

```bash
sudo bash deploy/application_server.sh --configure-smtp
```

Check app health, services, and database/admin configuration:

```bash
sudo systemctl status shopzy-web shopzy-orders --no-pager
sudo ss -lntp | grep ':8000'
curl -I --max-time 10 http://127.0.0.1:8000/
sudo bash deployment/three-tier/app/scripts/diagnose-auth.sh
```

The diagnostic asks for the ShopZy admin login password and checks the configured RDS endpoint, TLS, required tables, admin account/password hash, and local admin dashboard. It does not print passwords. The admin account is an application account, separate from the RDS master account. To reset only that account later, run `sudo bash deploy/application_server.sh --configure-admin`.

If the app is unhealthy:

```bash
sudo journalctl -u shopzy-web -n 100 --no-pager
sudo journalctl -u shopzy-orders -n 100 --no-pager
```

## 4. Install web-01

SSH to **web-01** from Windows PowerShell:

```powershell
ssh -i "C:\Users\mthen\Downloads\final-three-tier-spx-deployment-key.pem" ubuntu@WEB_PUBLIC_IP
```

On the Ubuntu instance:

```bash
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git
cd ~/Shopzy_Ecommerce
sudo bash deploy/web_server.sh
```

Enter the **app-01 private IPv4 address**, press Enter for app port `8000`, and optionally enter a DNS hostname. Press Enter at the hostname prompt if using the public IP only. The script installs Nginx, copies the existing `static/` assets, writes `/etc/nginx/sites-available/shopzy.conf`, enables it, disables conflicting default/old sites, and checks both the private app upstream and the HTTP ShopZy page. It listens on **port 80 only**.

Check on web-01:

```bash
sudo nginx -t
sudo systemctl status nginx --no-pager
sudo ss -lntp | grep ':80'
curl -I --max-time 10 http://127.0.0.1/
curl -I --max-time 10 http://APP_PRIVATE_IP:8000/
sudo grep -E 'listen 80|server APP_PRIVATE_IP:8000' /etc/nginx/sites-available/shopzy.conf
```

Replace `APP_PRIVATE_IP` in the two commands above with app-01's actual private address. The Nginx config must show that same address as the upstream and `listen 80 default_server`.

## 5. Verify from a browser

Open `http://WEB_PUBLIC_IP/`. Confirm the ShopZy storefront and static styling load. Then test:

1. `http://WEB_PUBLIC_IP/login`: request a customer OTP for an **existing registered customer email** and verify delivery and sign-in.
2. The **Admin** tab at `/login`: use `zohodesk@weltsphere.com` and the **ShopZy admin login password**, not the Hostinger mailbox password or RDS master password.
3. `/vendor/signup`: register a separate vendor account. Approve it in `/admin/vendors`, then log in at `/vendor/login`.

SMTP authentication at setup proves the server accepts the mailbox credentials; a real OTP request proves end-to-end email delivery. Signup itself does not require OTP in the current application. If OTP fails, check `shopzy-web` logs and whether app-01 can reach SMTP port 465. Never paste passwords or OTPs into issue reports.

## 6. Update and troubleshoot

To deploy a later code fix on app-01 without recreating RDS:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deploy/application_server.sh --update-code
```

To refresh Nginx config and static files on web-01:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deploy/web_server.sh
```

If the web EC2 shows the Nginx test page, inspect `sudo nginx -T` and `ls -l /etc/nginx/sites-enabled/`; rerun the web script with app-01's **private** address. If it shows 502, test `curl -I http://APP_PRIVATE_IP:8000/` from web-01 and inspect `shopzy-web` on app-01. If login returns to `/login` after redirect, verify `sudo grep '^SESSION_COOKIE_SECURE=' /etc/shopzy/shopzy.env` prints `false` for this HTTP deployment, then restart `shopzy-web`.

The current port-80 site sends login credentials and session traffic without transport encryption. Add HTTPS and change `SESSION_COOKIE_SECURE=true` before using production accounts or customer data.
