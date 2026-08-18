# ShopZy — Full Deployment Guide (Phase 1 + Phase 2)

Run these commands in order, on your EC2 instance, connected via PuTTY.
Security group ports needed: 22 (SSH), 80 (HTTP), 3306 (MySQL), 5000 (custom, for testing).

## 1. Update the system
```
sudo apt update
sudo apt upgrade -y
```

## 2. Install required software
```
sudo apt install -y python3-venv python3-pip unzip mysql-server nginx
```

## 3. Upload the project zip to the server
Use WinSCP (or the vsftpd method from your notes) to copy `techmspire-v2.zip`
into your home folder on the EC2 instance (e.g. `/home/ubuntu/`).

## 4. Unzip and enter the project folder
```
cd ~
unzip techmspire-v2.zip
cd techmspire-v2
```

## 5. Set up MySQL
```
sudo mysql -u root -p < db.sql
```
This creates the `ecommerce_db` database, all tables, sample products, and the
`techmspire` MySQL user. Then verify it:
```
sudo mysql -u root -p
SHOW DATABASES;
USE ecommerce_db;
SHOW TABLES;
SELECT * FROM products LIMIT 5;
exit
```

## 6. Python environment
```
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

## 7. Configure environment variables
```
cp .env.example .env
nano .env
```
Fill in:
- `DB_PASSWORD` — same password you set in `db.sql`
- `SECRET_KEY` — any random string
- `MAIL_USERNAME` / `MAIL_PASSWORD` — your Gmail address + App Password
  (generate at https://myaccount.google.com/apppasswords)

Save with `Ctrl+O`, `Enter`, then exit with `Ctrl+X`.

## 8. Make yourself an admin (for the demo)
Sign up on the site once first (so your user row exists), then run:
```
sudo mysql -u root -p
USE ecommerce_db;
UPDATE users SET is_admin = TRUE WHERE email = 'your-email@example.com';
exit
```
Now log out and log back in on the site — you'll see an "Admin" link in the nav.

## 9. Quick test run (before Nginx)
```
python3 app.py
```
Visit `http://<your-EC2-public-IP>:5000` in a browser. If the homepage loads
with products, everything is working. Stop it with `Ctrl+C`.

## 10. Set up Nginx as a reverse proxy
```
sudo cp techmspire.conf /etc/nginx/sites-available/
sudo ln -s /etc/nginx/sites-available/techmspire.conf /etc/nginx/sites-enabled/
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl restart nginx
sudo systemctl status nginx
```
`nginx -t` should say "syntax is ok" — if it errors, re-check step 10 before continuing.

## 11. Copy static files where Nginx expects them
```
sudo mkdir -p /var/www/html/static
sudo cp -r static/* /var/www/html/static/
```

## 12. Run the app with Gunicorn (production server)
```
source venv/bin/activate
gunicorn --bind 127.0.0.1:5000 app:app --daemon
```
`--daemon` keeps it running in the background even after you close PuTTY.

## 13. Final check
Visit `http://<your-EC2-public-IP>` (no `:5000` needed now — Nginx forwards
port 80 to Gunicorn on port 5000). Test: browse products, sign up, login,
add to cart, checkout, and (as admin) visit `/admin`.

## To restart the app after any code change
```
pkill gunicorn
cd ~/techmspire-v2
source venv/bin/activate
gunicorn --bind 127.0.0.1:5000 app:app --daemon
```

## Test coupon codes (already in the database)
- `WELCOME10` → 10% off
- `TECH20` → 20% off
