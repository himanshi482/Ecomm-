# ShopZy Ecommerce_Three_Tier

ShopZy uses Flask/Gunicorn, Jinja HTML templates, CSS, JavaScript, Hostinger SMTP for email OTP, and Amazon RDS for MySQL. Its storefront layout and application features are unchanged by the three-tier deployment.

## Current three-tier layout
**Create Two Ec2 Instances web-01 and app-01. Create RDS Mysql database instance and connect it with app-01**

```text
Browser -- HTTP :80 --> web EC2 (Nginx)
                      -- private TCP :8000 --> app EC2 (Gunicorn + Flask)
                                             -- TLS TCP :3306 --> private RDS MySQL
                                             -- SSL TCP :465 --> Hostinger SMTP
```

This deployment is **HTTP-only for now**. The web EC2 serves the storefront through its public IP on port 80. The app EC2 setting `SESSION_COOKIE_SECURE=false` lets customer, admin, and vendor login sessions work over HTTP. Move back to HTTPS and Secure cookies when TLS is enabled. No GitHub Actions variables or secrets are needed for the manual deployment.

## Prepare AWS

Use one VPC for the web EC2, app EC2, and private RDS MySQL instance. The RDS instance must have **Public access: No** and inbound TCP 3306 from the app EC2 security group. The web EC2 needs inbound TCP 80. Nginx connects to the app EC2's **private** IP on port 8000; the app EC2 needs inbound TCP 8000 from the web EC2. The app also needs outbound TCP 465 for Hostinger SMTP. These scripts do not create or change AWS security-group rules.

Keep the web EC2 public IP stable with an Elastic IP if you plan to publish a DNS name. DNS is optional when accessing the web EC2 by its public IP. Both EC2 instances run Ubuntu with `apt-get` and `systemd`.

## Clone the private repository

Clone `https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git` on both instances using an authorized GitHub credential or read-only deploy key. Do not put a GitHub token or any production password in the repository.

git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git

## App EC2 and RDS setup

On the **app EC2**:

```bash
git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce_Three_Tier.git
cd ~/Shopzy_Ecommerce_Three_Tier
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh
```

The script prompts for the RDS endpoint, RDS master login, and optionally Hostinger mailbox and ShopZy admin passwords. It creates `ecommerce_db` and a limited `shopzy_app` database user, imports `db.sql` only if the database is empty, writes the root-owned `/etc/shopzy/shopzy.env` (mode 600), and starts `shopzy-web` and `shopzy-orders`. The RDS master password is used only for provisioning. The ShopZy admin login is a separate account in the `users` table.

For HTTP-only login sessions, run:

```bash
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --http-only
```

To verify the database tables, TLS connection, admin password, and local dashboard:

```bash
sudo bash deployment/three-tier/app/scripts/diagnose-auth.sh
sudo systemctl status shopzy-web shopzy-orders --no-pager
curl -I http://127.0.0.1:8000/
```

For a later code fix without reimporting RDS, use `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --update-code`. To create or reset the ShopZy admin account without changing SMTP, use `--configure-admin`.

## Web EC2 setup

On the **web EC2**:

```bash
git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce_Three_Tier.git
cd ~/Shopzy_Ecommerce_Three_Tier
sudo bash deployment/three-tier/web/scripts/setup-web-complete.sh
```

Enter the app EC2 private IP and port `8000`. The public hostname is optional; press Enter to use only the web EC2 public IP. The script installs Nginx, copies the existing static assets, writes `/etc/nginx/sites-available/shopzy.conf`, disables the default and earlier redirect sites, and verifies that port 80 serves ShopZy. It does not run Certbot or configure port 443.

Verify on the web EC2 and from a browser:

```bash
sudo nginx -t
curl -I http://127.0.0.1/
```

Open `http://WEB_PUBLIC_IP/`. If you later use a hostname, point its DNS A record at the web EC2's stable public IP.

## Login and OTP

Customer email OTP uses the SMTP mailbox configured on the app EC2. The current Hostinger Email configuration uses `smtp.hostinger.com:465` with SSL. Login and password-reset OTP are supported; signup does not require OTP.

The admin account uses the Admin tab at `/login` and the ShopZy admin password selected during setup. Vendor accounts are separate: register at `/vendor/signup`, approve the account at `/admin/vendors`, then sign in at `/vendor/login`.

Keep `/etc/shopzy/shopzy.env` and all RDS, SMTP, admin, and GitHub credentials out of Git. For errors, inspect `sudo journalctl -u shopzy-web -u shopzy-orders -n 100 --no-pager` on the app EC2 and `sudo nginx -T` on the web EC2.

**For Testing of application, First Create Customer Account --> Test all Features --> Create Vendor Account --> Login to Admin Account and approve the Vendor account.**

See the [complete deployment runbook](DEPLOY.md), [three-tier deployment notes](deployment/three-tier/README.md), [app script](deploy/application_server.sh), and [web script](deploy/web_server.sh).


Connect to RDS DB from app Ec2 Instance

curl -fsSL https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem \
  -o rds-global-bundle.pem

ubuntu@ip-10-0-7-87:~/Shopzy_Ecommerce_Three_Tier$ sudo grep DB_PASSWORD /etc/shopzy/shopzy.env
DB_PASSWORD=315bd960853212e7872f123c12463e9157ab729b51b24e64

ubuntu@ip-10-0-7-87:~/Shopzy_Ecommerce_Three_Tier$ mysql --host=shopzy-db-01.cluster-cujaqseuilp0.us-east-1.rds.amazonaws.com \
      --port=3306 \
      --user=shopzy_app \
      --password \
      --ssl-verify-server-cert \
      --ssl-ca=./rds-global-bundle.pem \
      ecommerce_db

      
Enter password:
Reading table information for completion of table and column names
You can turn off this feature to get a quicker startup with -A
