#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the web EC2 from a checkout of this repository.
[[ ${EUID} -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ -r /dev/tty ]] || { echo "An interactive terminal is required." >&2; exit 1; }
SOURCE_DIR="${SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
[[ -f "$SOURCE_DIR/techmspire.conf" && -d "$SOURCE_DIR/static" ]] || { echo "Run from a complete repository checkout." >&2; exit 1; }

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

getent ahostsv4 "$DOMAIN" > /dev/null || { echo "The website hostname does not resolve yet. Create its DNS A record first." >&2; exit 1; }
curl -fsS --max-time 15 "http://$APP_HOST:$APP_PORT/" > /dev/null || { echo "Cannot reach the app. Check the app service and security group for port $APP_PORT." >&2; exit 1; }

install -d -m 0755 /var/www/shopzy/static
cp -a "$SOURCE_DIR/static/." /var/www/shopzy/static/
sed -e "s/10\.0\.2\.10:8000/$APP_HOST:$APP_PORT/" -e "s/server_name _;/server_name $DOMAIN;/" "$SOURCE_DIR/techmspire.conf" > /etc/nginx/sites-available/shopzy.conf
ln -sfn /etc/nginx/sites-available/shopzy.conf /etc/nginx/sites-enabled/shopzy.conf
if [[ -L /etc/nginx/sites-enabled/default && "$(readlink -f /etc/nginx/sites-enabled/default)" == /etc/nginx/sites-available/default ]]; then
    unlink /etc/nginx/sites-enabled/default
fi
nginx -t
systemctl enable --now nginx
systemctl reload nginx
curl -fsS --max-time 15 -H "Host: $DOMAIN" http://127.0.0.1/ > /dev/null

if ! command -v certbot > /dev/null; then
    snap install --classic certbot
    ln -sfn /snap/bin/certbot /usr/local/bin/certbot
fi
certbot --nginx --non-interactive --agree-tos --email "$CERT_EMAIL" --redirect --keep-until-expiring -d "$DOMAIN"
nginx -t
systemctl reload nginx
curl -fsS --max-time 20 "https://$DOMAIN/" > /dev/null
certbot renew --dry-run
echo "Web tier deployed at https://$DOMAIN/ and connected to the application EC2."
echo "Check HTTPS certificate renewal with: sudo certbot renew --dry-run"
