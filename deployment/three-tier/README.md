# ShopZy three-tier deployment

ShopZy runs on a public web EC2 (Nginx, HTTP port 80), a public app EC2 (Flask/Gunicorn, port 8000), and a private RDS MySQL instance (port 3306). The storefront layout, templates, static assets, and application routes remain unchanged. The active installation scripts are `deploy/web_server.sh` and `deploy/application_server.sh`; the scripts in this folder call those same entry points.

## App EC2

Clone the repository, then run `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh`. Provide the private RDS endpoint and database credentials at the prompts. The script installs dependencies, imports the ShopZy schema, and starts `shopzy-web` and `shopzy-orders`. Run `sudo bash deploy/application_server.sh --http-only` on an existing installation to set `SESSION_COOKIE_SECURE=false` and restart Gunicorn for this temporary HTTP-only deployment. The application must answer at `http://127.0.0.1:8000/`.

To configure customer OTP and admin access, run `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --configure-smtp`. Enter the Hostinger SMTP mailbox password and an admin login password at the hidden prompts. The script uses SMTP SSL on port 465 and creates or updates the admin account for `zohodesk@weltsphere.com`. Alternatively, `--configure-admin` repairs only the admin account without changing SMTP. Keep credentials in `/etc/shopzy/shopzy.env` on the app EC2, never in GitHub.

Vendors register at `/vendor/signup`; an admin approves them at `/admin/vendors`. Vendors then log in at `/vendor/login` with their own credentials.

For code updates after GitHub authentication is configured on the EC2, run:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --update-code
```

This updates code and restarts services without reimporting the database. Use `sudo bash deployment/three-tier/app/scripts/diagnose-auth.sh` to check RDS connectivity, TLS, required tables, the admin account, and a local login.

## Web EC2

Clone or copy the repository, then run `sudo bash deployment/three-tier/web/scripts/setup-web-complete.sh`. Enter the app EC2 private IP, accept port 8000, and leave the hostname blank to serve by public IP. The script installs Nginx, writes `/etc/nginx/sites-available/shopzy.conf`, removes conflicting default/stale enabled sites, and verifies the upstream and ShopZy page on port 80. Visit `http://<web-ec2-public-ip>/`.

## RDS MySQL

Follow [rds/README.md](rds/README.md) for the private MySQL instance and schema. The app EC2 must reach RDS TCP 3306. The web EC2 must reach the app EC2 TCP 8000. The website is intentionally HTTP-only for now; credentials and session traffic are unencrypted until HTTPS is enabled. Verify a real customer OTP from the public login page, since an SMTP connection test alone cannot prove delivery.
