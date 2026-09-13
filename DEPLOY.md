# ShopZy three-tier deployment

This deployment uses a public Nginx web server, a private Python application server, and a private Amazon Aurora MySQL cluster. Nginx serves `static/` and proxies dynamic requests to Gunicorn/Flask. Only the application server connects to Aurora.

## One-shot EC2 scripts (Ubuntu)

Both scripts run from a checkout of the **same repository revision** on their respective EC2 instances. They install packages, copy files, configure services, and verify the upstream connection. Run the application script first, then the web script. AWS VPC subnets, security groups, Aurora cluster, and HTTPS certificates must already be provisioned.

1. Create a root-owned `/etc/shopzy/shopzy.env` on the **application EC2** from `.env.example` and fill in `SECRET_KEY`, Aurora writer `DB_HOST`, `DB_USER`, `DB_PASSWORD`, and `DB_NAME=ecommerce_db`. Set `DB_SSL_CA=/etc/ssl/certs/global-bundle.pem`; the script downloads the official RDS bundle if it is absent. Set the file mode to 600. Create the `DB_USER` on Aurora with access to `ecommerce_db` before running. Keep Aurora administrator credentials out of this service environment file.
2. Run `sudo bash deploy/application_server.sh` on the **application EC2**. It prompts for the Aurora administrator credentials unless `RDS_ADMIN_USER` and `RDS_ADMIN_PASSWORD` are supplied in its process environment. It imports `db.sql` only when `ecommerce_db` has no tables, checks the app user's TLS connection, and starts Gunicorn and the order worker. Set `CONFIG_FILE` if the environment file is elsewhere.
3. Run `sudo APP_HOST=<application-private-IP> bash deploy/web_server.sh` on the **web EC2**. Set `APP_PORT` if Gunicorn does not use 8000. It installs Nginx, copies `static/`, configures the private upstream, and checks connectivity through Nginx.

The scripts exit on failed connections. They do not create the Aurora cluster, configure AWS security groups, migrate existing data, or install a production HTTPS certificate. The application script skips the demo seed import when it detects existing tables; use a reviewed migration for an existing database.

## Network and access

- Put Nginx in a public subnet. Allow inbound 80/443 from users and SSH only from your management network.
- Put the application server in a private subnet. Allow inbound TCP 8000 **only from the Nginx security group**. Allow outbound TCP 3306 to Aurora and outbound SMTP as needed.
- Put Aurora MySQL in private database subnets. Allow inbound TCP 3306 **only from the application server security group**. Use the Aurora **writer cluster endpoint** for `DB_HOST`.
- Configure HTTPS on Nginx or a trusted load balancer before production use. If TLS terminates at a load balancer, configure its forwarded-protocol handling deliberately; do not expose Gunicorn directly to the internet.
- Store application secrets in a root-readable environment file or a secret manager, never in Git. Use a strong shared `SECRET_KEY` on every app instance.

## 1. Prepare Aurora

Create an Aurora MySQL-compatible cluster, record its writer endpoint, and import `db.sql` as the database administrator. The script creates `ecommerce_db`, tables, and demo seed data; it no longer creates a localhost user with a fixed password. It is intended for a **new database**, not as a migration for existing production data.

Create a separate least-privilege application user on Aurora with access to `ecommerce_db`. Restrict its host scope to the application subnet or use a security-group-controlled connection. Record the user and password securely. Obtain the current Amazon RDS CA bundle on the app host and set `DB_SSL_CA` to its path. The application enables certificate and hostname verification when that setting is present.

For existing MySQL data, take a backup and use a reviewed migration and import plan instead of replaying the seed script.

## 2. Prepare the private application server

Install Python 3, `python3-venv`, and system packages required by the pinned Python dependencies. Deploy the repository under `/opt/shopzy`, create a `shopzy` service account, then run:

```sh
cd /opt/shopzy
python3 -m venv venv
venv/bin/pip install -r requirements.txt
sudo mkdir -p /etc/shopzy
sudo cp .env.example /etc/shopzy/shopzy.env
sudo chmod 600 /etc/shopzy/shopzy.env
```

Edit `/etc/shopzy/shopzy.env`: set `SECRET_KEY`, the Aurora writer endpoint, database credentials, `DB_SSL_CA`, and SMTP credentials if email is required. Leave `SESSION_COOKIE_SECURE=true` when serving users over HTTPS. Never use the example values as production credentials.

Install the two service units from `deploy/` into `/etc/systemd/system/`, then run:

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now shopzy-web shopzy-orders
sudo systemctl status shopzy-web shopzy-orders
```

Gunicorn listens on private TCP port 8000. `shopzy-orders` runs the order progression loop separately. The worker uses an Aurora advisory lock so simultaneous workers do not advance an order twice, but deploy one worker service as the normal configuration.

## 3. Prepare the public Nginx web server

Install Nginx. Deploy the same repository revision's `static/` directory to `/var/www/shopzy/static/`. In `techmspire.conf`, replace `10.0.2.10` with the private application-server IP or private DNS name. Install that file as an Nginx site and validate it:

```sh
sudo cp techmspire.conf /etc/nginx/sites-available/shopzy.conf
sudo ln -s /etc/nginx/sites-available/shopzy.conf /etc/nginx/sites-enabled/shopzy.conf
sudo nginx -t
sudo systemctl reload nginx
```

Configure a real hostname and HTTPS certificate in Nginx (or terminate TLS at a trusted load balancer). The supplied site listens on port 80 as a deployment starting point; do not use HTTP for customer logins or checkout in production. If Nginx terminates TLS, set the HTTPS server block's `X-Forwarded-Proto` header to `$scheme`.

## 4. Verify

From the application server, confirm it can reach Aurora on port 3306 and that `shopzy-web` logs show a successful startup. From the Nginx server, test the private Gunicorn address on port 8000 and check `nginx -t`. Through the public HTTPS endpoint, test homepage and static assets, signup/login, cart, checkout, admin pages, PDF invoice generation, and email flows. Check that only one order progression event appears per status transition.

Do not open MySQL or Gunicorn ports to the public internet. Review AWS security groups, backups, Aurora failover, and monitoring before cutover.
