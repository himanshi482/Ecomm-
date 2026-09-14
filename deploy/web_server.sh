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
read -r -p "Public website hostname (optional; press Enter for public IP only): " DOMAIN < /dev/tty
DOMAIN="${DOMAIN:-_}"

[[ "$APP_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Invalid app host." >&2; exit 1; }
[[ "$APP_PORT" =~ ^[0-9]+$ ]] && (( APP_PORT >= 1 && APP_PORT <= 65535 )) || { echo "Invalid app port." >&2; exit 1; }
[[ "$DOMAIN" == _ || "$DOMAIN" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { echo "Invalid website hostname." >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y nginx curl ca-certificates

install -d -m 0755 /var/www/shopzy/static
cp -a "$SOURCE_DIR/static/." /var/www/shopzy/static/
sed -e "s/10\\.0\\.2\\.10:8000/$APP_HOST:$APP_PORT/" \
    -e "s/server_name _;/server_name $DOMAIN;/" \
    -e "s/listen 80;/listen 80 default_server;/" \
    "$SOURCE_DIR/techmspire.conf" > /etc/nginx/sites-available/shopzy.conf
ln -sfn /etc/nginx/sites-available/shopzy.conf /etc/nginx/sites-enabled/shopzy.conf
# Disable prior IP and redirect sites so ShopZy is the only HTTP default.
for stale_site in shopzy-ip.conf shopzy-canonical.conf default; do
    if [[ -L "/etc/nginx/sites-enabled/$stale_site" ]]; then
        unlink "/etc/nginx/sites-enabled/$stale_site"
    fi
done
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo "Installed HTTP Nginx site: /etc/nginx/sites-available/shopzy.conf"
echo "Application upstream: $APP_HOST:$APP_PORT"
curl -fsS --max-time 15 "http://$APP_HOST:$APP_PORT/" > /dev/null || {
    echo "Cannot reach the app. Check shopzy-web and the app EC2 port $APP_PORT." >&2
    exit 1
}
page_ready=false
for attempt in {1..10}; do
    if page=$(curl -fsS --max-time 5 -H "Host: 127.0.0.1" http://127.0.0.1/) && [[ "$page" == *ShopZy* ]]; then
        page_ready=true
        break
    fi
    sleep 1
done
[[ "$page_ready" == true ]] || { echo "Nginx did not serve ShopZy. Inspect sudo nginx -T." >&2; exit 1; }
echo "Web tier serves ShopZy over HTTP port 80."
