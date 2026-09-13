#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the web EC2 from a checkout of this repository.
[[ ${EUID} -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ -r /dev/tty ]] || { echo "An interactive terminal is required." >&2; exit 1; }
SOURCE_DIR="${SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
[[ -f "$SOURCE_DIR/techmspire.conf" && -f "$SOURCE_DIR/deploy/shopzy-ip.conf" && -d "$SOURCE_DIR/static" ]] || { echo "Run from a complete repository checkout." >&2; exit 1; }

read -r -p "Application EC2 PRIVATE IPv4 address or private DNS: " APP_HOST < /dev/tty
read -r -p "Application port [8000]: " APP_PORT < /dev/tty
APP_PORT="${APP_PORT:-8000}"
read -r -p "Public website hostname (DNS A record must point to this web EC2): " DOMAIN < /dev/tty
read -r -p "Email for HTTPS certificate notices: " CERT_EMAIL < /dev/tty

[[ "$APP_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Invalid app host." >&2; exit 1; }
[[ "$APP_PORT" =~ ^[0-9]+$ ]] && (( APP_PORT >= 1 && APP_PORT <= 65535 )) || { echo "Invalid app port." >&2; exit 1; }
[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { echo "A valid public hostname is required." >&2; exit 1; }
[[ "$CERT_EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { echo "Invalid certificate email." >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y nginx curl ca-certificates snapd

# Configure Nginx before connectivity checks so a failure cannot leave its test page active.
install -d -m 0755 /var/www/shopzy/static
cp -a "$SOURCE_DIR/static/." /var/www/shopzy/static/
sed -e "s/10\.0\.2\.10:8000/$APP_HOST:$APP_PORT/" \
    -e "s/server_name _;/server_name $DOMAIN;/" \
    "$SOURCE_DIR/techmspire.conf" > /etc/nginx/sites-available/shopzy.conf
install -m 0644 "$SOURCE_DIR/deploy/shopzy-ip.conf" /etc/nginx/sites-available/shopzy-ip.conf
ln -sfn /etc/nginx/sites-available/shopzy.conf /etc/nginx/sites-enabled/shopzy.conf
ln -sfn /etc/nginx/sites-available/shopzy-ip.conf /etc/nginx/sites-enabled/shopzy-ip.conf
# Remove the redirect site left by the reverted deployment version, if present.
if [[ -L /etc/nginx/sites-enabled/shopzy-canonical.conf ]]; then
    unlink /etc/nginx/sites-enabled/shopzy-canonical.conf
fi
if [[ -L /etc/nginx/sites-enabled/default ]]; then
    unlink /etc/nginx/sites-enabled/default
elif [[ -f /etc/nginx/sites-enabled/default ]]; then
    mv /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.disabled-by-shopzy
fi
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo "Installed Nginx site: /etc/nginx/sites-available/shopzy.conf"
echo "Application upstream: $APP_HOST:$APP_PORT"
grep -E 'server |server_name|proxy_pass' /etc/nginx/sites-available/shopzy.conf
curl -fsS --max-time 15 "http://$APP_HOST:$APP_PORT/" > /dev/null || { echo "Cannot reach the app. Check shopzy-web on the app EC2 and allow port $APP_PORT from the web EC2 security group." >&2; exit 1; }
if ! page=$(curl -fsS --max-time 15 -H "Host: $DOMAIN" http://127.0.0.1/); then
    echo "Nginx could not reach the ShopZy app. Inspect: sudo nginx -T" >&2
    exit 1
fi
if [[ "$page" != *ShopZy* ]]; then
    echo "Nginx returned a page other than ShopZy. Inspect: sudo nginx -T" >&2
    exit 1
fi
if ! ip_page=$(curl -fsS --max-time 15 -H "Host: 127.0.0.1" http://127.0.0.1/); then
    echo "Nginx cannot serve the storefront by web EC2 IP." >&2
    exit 1
fi
[[ "$ip_page" == *ShopZy* ]] || { echo "Bare-IP HTTP returned a page other than ShopZy." >&2; exit 1; }
getent ahostsv4 "$DOMAIN" > /dev/null || { echo "ShopZy works on HTTP, but the domain does not resolve yet. Create its DNS A record before HTTPS setup." >&2; exit 1; }

if ! command -v certbot > /dev/null; then
    snap install --classic certbot
    ln -sfn /snap/bin/certbot /usr/local/bin/certbot
fi
certbot --nginx --non-interactive --agree-tos --email "$CERT_EMAIL" --redirect --keep-until-expiring -d "$DOMAIN"
nginx -t
systemctl reload nginx
curl -fsS --max-time 20 "https://$DOMAIN/" > /dev/null
ip_page=$(curl -fsS --max-time 15 -H "Host: 127.0.0.1" http://127.0.0.1/)
[[ "$ip_page" == *ShopZy* ]] || { echo "Bare-IP HTTP stopped serving ShopZy after HTTPS setup." >&2; exit 1; }
certbot renew --dry-run
echo "Web tier deployed at https://$DOMAIN/ and connected to the application EC2."
echo "Check HTTPS certificate renewal with: sudo certbot renew --dry-run"
