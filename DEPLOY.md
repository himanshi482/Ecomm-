# ShopZy deployment on EC2 and private RDS MySQL

The current deployment uses HTTP port 80 on a public web EC2, Gunicorn port 8000 on a separate app EC2, and a private Amazon RDS MySQL instance on port 3306. Hostinger SMTP sends website login/reset OTP over SSL port 465. Storefront templates and static assets are unchanged.

## AWS preparation

1. Put both EC2 instances and the RDS instance in one VPC. RDS must have Public access set to No.
2. Allow the web EC2 to receive TCP 80. Permit the web EC2 to reach the app's **private** IP on TCP 8000. Permit the app EC2 to reach RDS on TCP 3306 and Hostinger SMTP on TCP 465. The scripts do not modify security groups.
3. Record the RDS endpoint, RDS master username/password, app EC2 private IP, and web EC2 public IP.
4. For a stable DNS hostname, associate an Elastic IP with the web EC2 and point the hostname's A record to it. DNS is optional for public-IP access.

## Install the app tier and database

Clone the private repository on the app EC2 using a deploy key or authorized GitHub credential:

```bash
git clone https://github.com/Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git
cd Shopzy_Ecommerce
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh
```

Enter the RDS endpoint and master credentials when prompted. The script creates `ecommerce_db`, a limited `shopzy_app` MySQL user, and tables/seed data if the database is empty. It downloads the AWS RDS CA bundle and verifies TLS connectivity. It also installs Gunicorn and the order worker.

If prompted to configure Hostinger SMTP and the ShopZy admin account, choose Y and enter the mailbox password and a separate new ShopZy admin password. For HTTP-only login sessions:

```bash
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --http-only
sudo bash deployment/three-tier/app/scripts/diagnose-auth.sh
sudo systemctl status shopzy-web shopzy-orders --no-pager
curl -I http://127.0.0.1:8000/
```

The diagnostic checks RDS TLS, key tables, the admin row and password hash, and local admin login without printing passwords. The worker should remain running across its 20-second order-progression cycle.

## Install the web tier

Clone the repository on the web EC2, then run:

```bash
cd Shopzy_Ecommerce
sudo bash deployment/three-tier/web/scripts/setup-web-complete.sh
```

Enter the app EC2 **private** IP, port 8000, and optionally a public hostname. For public-IP-only access, press Enter at the hostname prompt. The script configures Nginx on port 80, serves `/static/`, and proxies all other requests to Gunicorn. It disables the default Nginx site and checks the resulting ShopZy page.

```bash
sudo nginx -t
curl -I http://127.0.0.1/
```

From another computer, open `http://WEB_PUBLIC_IP/`, `/login`, and `/vendor/login`. Customer OTP requires an existing customer email account. The admin uses the Admin tab at `/login`; a vendor must sign up separately and be approved at `/admin/vendors`.

## Later code updates

After pulling a new revision on the app EC2, run `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --update-code`. This updates the deployed Python files and restarts the app and order worker without reimporting RDS. The web EC2 script can be rerun to refresh Nginx and static assets. `--configure-admin` resets the ShopZy admin account without changing SMTP.

HTTP-only deployment leaves traffic and session cookies unencrypted in transit. When TLS is enabled later, update the web Nginx configuration and set `SESSION_COOKIE_SECURE=true` in `/etc/shopzy/shopzy.env`, then restart `shopzy-web`.
