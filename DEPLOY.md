# ShopZy: two public EC2 instances and private Aurora MySQL

The application UI is unchanged. Deploy from the same repository revision on two Ubuntu EC2 instances: one public web EC2 running Nginx and one public app EC2 running Gunicorn/Flask. Aurora MySQL stays private. Nginx connects to the **private** IP or DNS of the app EC2, even though the app EC2 also has a public IP.

## AWS prerequisites

1. Create a VPC with an internet gateway and public subnets for both EC2 instances. Give each EC2 a public IPv4 address. An Elastic IP is recommended for the web EC2.
2. Create an Aurora MySQL-compatible cluster in a DB subnet group with private subnets in at least two Availability Zones. Set public access to **No**. Record the writer cluster endpoint and administrator credentials. The app script creates `ecommerce_db`, an application user, and tables; do not pre-import `db.sql`.
3. Set security groups:
   - Web EC2: inbound 80 and 443 from users, 22 only from your management IP.
   - App EC2: inbound 8000 only from the web EC2 security group, 22 only from your management IP.
   - Aurora: inbound 3306 only from the app EC2 security group.
   - App EC2: allow outbound 3306 to Aurora, 587 to Gmail, and internet access for packages, GitHub, and the RDS CA bundle.
4. Point a DNS A record for the website hostname at the web EC2's public/Elastic IP. Ports 80 and 443 must be reachable for HTTPS certificate issuance.
5. Obtain a Gmail or Google Workspace **App Password** for the sender account after enabling 2-Step Verification. The app sends email OTP through `smtp.gmail.com:587`. The OTP test recipient must be an inbox you can inspect.
6. Clone this private repository on **both** EC2 instances, using a read-only GitHub deploy key or other authorized GitHub credential. Run the scripts from each clone.

## Run the app script first

On the **app EC2**:

```bash
cd Shopzy_Ecommerce
sudo bash deploy/application_server.sh
```

The script prompts for the Aurora writer endpoint, desired application DB username, Gmail sender and App Password, Aurora administrator credentials, and an email address for a real test OTP. It generates a database password and Flask secret, creates the database and application user, imports `db.sql` only if there are no tables, writes `/etc/shopzy/shopzy.env` with mode 600, installs dependencies, starts the Gunicorn and order-worker services, and invokes the OTP endpoint. Check the test inbox. On a repeat run, it reuses the existing app configuration and prompts for the administrator and test email again.

## Run the web script second

On the **web EC2**:

```bash
cd Shopzy_Ecommerce
sudo bash deploy/web_server.sh
```

The script prompts for the app EC2 **private** IP/DNS and port (default 8000), the public website hostname, and a certificate contact email. It installs Nginx, copies static assets, configures the reverse proxy, obtains a Let's Encrypt certificate through Certbot, redirects HTTP to HTTPS, and checks the public HTTPS endpoint.

## Verify

Open the HTTPS website. Sign up with an email inbox you control, log out, choose **Login with OTP instead**, and request a code for the registered email. The response should say `OTP sent to your email.` Enter the received code within 10 minutes and confirm login works. Test **Forgot password** in the same way. Phone/SMS OTP is not configured.

If a deployment step fails, inspect the messages printed by the script. For service logs on the app EC2, run `sudo journalctl -u shopzy-web -u shopzy-orders -n 100 --no-pager`. For Nginx validation on the web EC2, run `sudo nginx -t`. Confirm the web security group can reach the app's private port 8000 and the app security group can reach Aurora port 3306 and Gmail port 587.

The scripts assume the AWS resources, website DNS, and Gmail App Password already exist. They do not create EC2 instances, the Aurora cluster, security groups, or DNS records. Existing production databases require a reviewed migration; the script skips importing seed data when it sees existing tables.
