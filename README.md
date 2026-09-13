# ShopZy Ecommerce

ShopZy is a Flask ecommerce application with server-rendered HTML/Jinja templates, CSS, JavaScript, and an Aurora MySQL-compatible database. This repository includes two interactive Ubuntu EC2 deployment scripts. The storefront templates, styling, and JavaScript are unchanged by the deployment work.

## AWS architecture

```mermaid
flowchart LR
  U[Customer browser] -->|HTTPS 443| W[Public web EC2: Nginx]
  W -->|Private VPC TCP 8000| A[Public app EC2: Gunicorn + Flask]
  A -->|Private VPC TLS 3306| D[(Private Aurora MySQL)]
  A -->|STARTTLS 587| G[Gmail SMTP: email OTP]
```

Both EC2 instances have public IPv4 addresses for setup, but Nginx must use the **app EC2 private IP or private DNS**. The app port must not be open to all internet clients. Aurora must have **Public access: No**. These scripts do not create the AWS resources; create them first using the steps below.

## Before you start

Have an AWS account with permission to create VPC, EC2, security groups, RDS, and an Elastic IP. Choose one AWS Region. Have a public domain name that you can point at the web EC2. SMTP credentials for email OTP can be configured after the web app is running. Use a new, empty RDS MySQL or Aurora database for the automatic schema import. Both EC2 instances need access to this private repository through a read-only GitHub deploy key or another authorized credential.

The scripts use `apt-get` and `systemd`; use Ubuntu Server on both EC2 instances. Record these values as you create them:

| Value | Used for |
| --- | --- |
| RDS MySQL instance endpoint (or Aurora writer endpoint) | Prompt on app EC2 |
| RDS database administrator username and password | Prompt on app EC2; not saved to the service environment |
| SMTP server, sender account, and password | Configure on the app EC2 after deployment for website OTP |
| App EC2 private IPv4 address or private DNS | Prompt on web EC2 |
| Public website hostname and certificate email | Prompt on web EC2 |
| Web EC2 Elastic IP | DNS A record |

No GitHub Actions secrets or variables are needed for this manual EC2 deployment.

## 1. Build the VPC and subnets

In the AWS console, open **VPC** and create/select one VPC with DNS resolution and DNS hostnames enabled. Provide public subnets for the two EC2 instances and at least two **private database subnets in different Availability Zones**. Attach an internet gateway. The public subnets' route table must send `0.0.0.0/0` to the internet gateway. The private database subnets must not have a route to that gateway. Create an RDS DB subnet group containing the private database subnets.

Because both EC2 instances are public, they can reach Ubuntu package repositories, GitHub, the RDS CA bundle, and Gmail without a NAT gateway. This topology still routes Nginx-to-app and app-to-Aurora traffic over private VPC addresses.

## 2. Create security groups

Create these security groups in the same VPC:

| Security group | Inbound rules |
| --- | --- |
| `shopzy-web-sg` | TCP 80 and 443 from `0.0.0.0/0`; TCP 22 only from your administration IP |
| `shopzy-app-sg` | TCP 8000 **only from `shopzy-web-sg`**; TCP 22 only from your administration IP |
| `shopzy-db-sg` | TCP 3306 **only from `shopzy-app-sg`** |

Allow the app EC2 outbound TCP 3306 to Aurora, TCP 587 to Gmail, and HTTP/HTTPS for installation. The web EC2 needs outbound TCP 8000 to the app and HTTP/HTTPS for installation and certificate issuance. Default allow-all outbound rules can be narrowed after deployment. Do not add an inbound `0.0.0.0/0` rule for 8000 or 3306.

## 3. Launch the two EC2 instances

In **EC2 → Launch instance**, create `shopzy-app` in a public subnet with public IPv4 enabled and `shopzy-app-sg`. Create `shopzy-web` in a public subnet with public IPv4 enabled and `shopzy-web-sg`. Use Ubuntu Server and an SSH key pair you can access. Choose instance sizes and storage for your expected traffic and the repository's static images.

Allocate and associate an **Elastic IP** with the web EC2. Record the app EC2's **private IPv4 address** from its EC2 details. The web deployment script will ask for that private address, not the app's public address. You may administer either EC2 through SSH from your allowed IP or through AWS Systems Manager if configured.

## 4. Create private Aurora MySQL

In **RDS → Create database**, choose **Amazon Aurora → Aurora MySQL-Compatible Edition**. Use the VPC above, select the DB subnet group containing your private database subnets, set **Public access: No**, and attach `shopzy-db-sg`. Create a writer DB instance and set a strong administrator password. Wait until the cluster is available, then copy its **writer cluster endpoint** from RDS.

Do not import `db.sql` manually for a new deployment. The app EC2 script creates `ecommerce_db`, a separate application DB user with data access, and the tables/seed data. It skips the import when tables already exist. For an existing production database, back it up and prepare a reviewed migration rather than replaying seed data.

## 5. Prepare DNS and SMTP credentials

Create a DNS **A record** for a hostname such as `shop.example.com` pointing to the web EC2 Elastic IP. Wait for it to resolve before running the web script. Port 80 must be reachable from the internet for Let's Encrypt validation, and port 443 must be open for the site.

Email OTP is a website runtime feature, not an EC2 deployment prerequisite. The app currently supports authenticated SMTP with STARTTLS on port `587`. Obtain the SMTP host, full sender address, and password or provider-specific app password from your mail provider. For a paid Zoho Mail organization, Zoho lists `smtppro.zoho.com:587`; confirm the exact server in that mailbox's Zoho configuration. Phone/SMS OTP has no provider in this application.

## 6. Clone this private repository on both EC2 instances

On **each** EC2, install Git and generate a distinct read-only deploy key:

```bash
sudo apt-get update
sudo apt-get install -y git
ssh-keygen -t ed25519 -f "$HOME/.ssh/shopzy_deploy" -N ""
cat "$HOME/.ssh/shopzy_deploy.pub"
```

In the GitHub repository, open **Settings → Deploy keys → Add deploy key** and add that EC2's printed public key with **read-only** access. Repeat for the other EC2 with its own key. Verify GitHub's SSH host-key fingerprint when first connecting. Then run on each EC2:

```bash
GIT_SSH_COMMAND="ssh -i $HOME/.ssh/shopzy_deploy -o IdentitiesOnly=yes" \
  git clone git@github.com:Weltsphere-Technologies-Pvt-Ltd/Shopzy_Ecommerce.git
cd Shopzy_Ecommerce
git branch --show-current
```

Use the same `main` revision on both servers. The interactive scripts must be merged into `main` before cloning it.

## 7. Deploy the application EC2 first

On **`shopzy-app`**:

```bash
cd ~/Shopzy_Ecommerce
sudo bash deploy/application_server.sh
```

The script installs its packages, prompts for the RDS MySQL instance endpoint (or Aurora writer endpoint) and administrator credentials, generates an application DB password and Flask secret, creates `ecommerce_db` and the application DB user, imports the schema if empty, downloads the current RDS CA bundle, and writes `/etc/shopzy/shopzy.env` with mode `600`. It installs Gunicorn and the dedicated order worker as systemd services. SMTP is configured separately after the application is online. The installer does not ask for an email password or send an OTP.

On a repeat run the script reuses its existing service configuration and asks for the administrator credentials again. To troubleshoot on the app EC2:

```bash
sudo systemctl status shopzy-web shopzy-orders --no-pager
sudo journalctl -u shopzy-web -u shopzy-orders -n 100 --no-pager
curl -I http://127.0.0.1:8000/
```

## 8. Deploy the web EC2 second

On **`shopzy-web`**:

```bash
cd ~/Shopzy_Ecommerce
sudo bash deploy/web_server.sh
```

Enter the app EC2 **private** IP/DNS and port `8000`, the public website hostname, and a certificate contact email. The script checks the app upstream, installs Nginx, copies the existing static assets, configures the proxy, obtains a Let's Encrypt certificate with Certbot, redirects HTTP to HTTPS, checks the live HTTPS page, and runs a certificate-renewal dry run.

To troubleshoot on the web EC2:

```bash
sudo nginx -t
sudo systemctl status nginx --no-pager
curl -I https://shop.example.com/
```

Replace `shop.example.com` with your hostname.

## Configure Hostinger SMTP and the ShopZy administrator

On the **app EC2**, pull the latest scripts and run the focused setup:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --configure-smtp
```

Enter the **Hostinger mailbox password** and then choose a **new, separate ShopZy admin login password** at the hidden prompts. The script authenticates to `smtp.hostinger.com:465` with SSL, stores the mailbox credential only in `/etc/shopzy/shopzy.env` (mode `600`), creates or updates the ShopZy admin account `zohodesk@weltsphere.com` in RDS with a password hash, installs the updated app code, and restarts Gunicorn. This mode does not reimport the database. Log out and log in as that admin email using the new ShopZy admin password.

The sender must be a real Hostinger Email mailbox. Hostinger's Titan Email service uses a different SMTP host; check **hPanel → Emails → Connect Apps & Devices** for the exact mailbox settings. If SMTP authentication fails, the script leaves the existing configuration untouched. For connection failures, check app EC2 outbound TCP 465 and `sudo journalctl -u shopzy-web -n 100 --no-pager`.

Request an OTP on the public HTTPS login page using an existing customer email account to verify delivery. Login and password-reset email OTP are supported; signup currently does not require OTP.

To repair admin access later without reentering the working SMTP password:

```bash
cd ~/Shopzy_Ecommerce
git pull origin main
sudo bash deployment/three-tier/app/scripts/setup-app-complete.sh --configure-admin
```

The admin uses the Admin tab at `/login` with the new ShopZy admin password, or can request an email OTP; both routes send the admin to `/admin`. A vendor must register separately at `/vendor/signup`, wait for approval at `/admin/vendors`, then use `/vendor/login` with that vendor account's password.

## 9. Verify the storefront and OTP

Open the HTTPS site and verify the homepage, images, product pages, signup, login, cart, checkout, and invoice download. For email OTP, sign up with an email inbox you control, log out, choose **Login with OTP instead**, and request a code for that registered email. The response must say `OTP sent to your email.` Enter the code from the inbox within 10 minutes and confirm login succeeds. Repeat through **Forgot password**.

If mail fails, verify the provider's SMTP credentials, outbound port 587, and app logs. The OTP route writes a code to the database before attempting delivery, so a database row by itself is not proof that mail arrived. Keep `/etc/shopzy/shopzy.env` out of Git. The RDS administrator password is requested at the terminal and is not written to that service file.

## References

- [Three-tier deployment structure](deployment/three-tier/README.md)

- [Detailed deployment notes](DEPLOY.md)
- [Application EC2 script](deploy/application_server.sh)
- [Web EC2 script](deploy/web_server.sh)
- [AWS Aurora cluster creation](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/Aurora.CreateInstance.html)
- [AWS VPC internet access](https://docs.aws.amazon.com/en_en/vpc/latest/userguide/VPC_Internet_Gateway.html)
- [GitHub deploy keys](https://docs.github.com/en/enterprise-cloud%40latest/authentication/connecting-to-github-with-ssh/managing-deploy-keys)
- [Google App Passwords](https://support.google.com/accounts/answer/185833?hl=en)
- [Certbot for Nginx](https://certbot.eff.org/instructions?os=snap&ws=nginx)
