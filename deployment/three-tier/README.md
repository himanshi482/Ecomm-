# ShopZy three-tier deployment

This folder follows the app / web / RDS layout of the SPX three-tier deployment. ShopZy keeps its existing Flask storefront, templates, static assets, and port 8000. Its active implementation remains in `deploy/application_server.sh`, `deploy/web_server.sh`, and `techmspire.conf`; these entry points call the same scripts.

- **App EC2:** `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh` for initial deployment. The script prompts for RDS credentials, installs Gunicorn, and optionally configures Hostinger SMTP and a ShopZy admin account. On an existing installation, run `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --configure-smtp`. That mode prompts for the Hostinger mailbox password and a new admin login password, checks SMTP SSL on port 465, creates or updates the admin account for `zohodesk@weltsphere.com`, and restarts the app. It does not reimport RDS data.
- **Admin repair on an existing app:** `sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --configure-admin` prompts only for a new ShopZy admin password, creates or updates the account for `zohodesk@weltsphere.com`, and restarts the app. It leaves the working SMTP configuration unchanged.
- **Vendor access:** Vendors register at `/vendor/signup`, then an admin approves them at `/admin/vendors`. Vendors use their own email and password at `/vendor/login`; the ShopZy admin credentials do not log in to the vendor portal.
- **Web EC2:** `sudo bash deployment/three-tier/web/scripts/setup-web-complete.sh`. Enter the app EC2 private IP, port 8000, public hostname, and certificate email. The script configures Nginx in `/etc/nginx/sites-available/shopzy.conf`.
- **RDS MySQL:** Follow [rds/README.md](rds/README.md). Keep the DB private and allow TCP 3306 only from the app security group.

No SMTP or admin passwords belong in GitHub. The actual SMTP credential is stored only in `/etc/shopzy/shopzy.env` on the app EC2. Verify OTP from the public HTTPS customer login page using a registered customer email; SMTP authentication alone does not prove delivery.

## Check a live admin login against RDS

On the app EC2, run:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deployment/three-tier/app/scripts/diagnose-auth.sh
```

Enter the ShopZy admin login password at the hidden prompt. The script checks the configured RDS endpoint, TLS, required tables, admin row and password hash, running Gunicorn database settings, and a local Flask login/dashboard request. It prints no database or login password. If the local dashboard returns HTTP 200 but the browser fails, inspect the browser login URL/cookies and the web proxy; if it fails locally, share the output and `sudo journalctl -u shopzy-web -n 80 --no-pager`.

## Canonical HTTPS login

ShopZy uses `SESSION_COOKIE_SECURE=true`. Log in through the HTTPS hostname, not the web EC2's public HTTP IP: a browser will not send a Secure session cookie over HTTP. The web setup script installs a default HTTP server that redirects bare-IP requests to the hostname. Re-run the web setup script after pulling `main`, then verify `curl -I http://WEB_PUBLIC_IP/login` returns a `Location: https://YOUR_DOMAIN/login` header. Use a fresh browser session on the HTTPS domain for admin and vendor login.
