#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the public Ubuntu EC2 from a checkout of this repository.
# Required: APP_HOST=<private application EC2 IP or DNS>
# Optional: APP_PORT=8000 SOURCE_DIR=<checkout root>
if [[ ${EUID} -ne 0 ]]; then echo "Run as root (sudo)." >&2; exit 1; fi
: "${APP_HOST:?Set APP_HOST to the private application server address}"
APP_PORT="${APP_PORT:-8000}"
SOURCE_DIR="${SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
[[ "$APP_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Invalid APP_HOST" >&2; exit 1; }
[[ "$APP_PORT" =~ ^[0-9]+$ ]] && (( APP_PORT >= 1 && APP_PORT <= 65535 )) || { echo "Invalid APP_PORT" >&2; exit 1; }
[[ -f "$SOURCE_DIR/techmspire.conf" && -d "$SOURCE_DIR/static" ]] || { echo "Missing repository files in SOURCE_DIR" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y nginx curl ca-certificates

install -d -m 0755 /var/www/shopzy/static
cp -a "$SOURCE_DIR/static/." /var/www/shopzy/static/
sed -e "s/10\.0\.2\.10:8000/$APP_HOST:$APP_PORT/" "$SOURCE_DIR/techmspire.conf" > /etc/nginx/sites-available/shopzy.conf
ln -sfn /etc/nginx/sites-available/shopzy.conf /etc/nginx/sites-enabled/shopzy.conf
if [[ -L /etc/nginx/sites-enabled/default && "$(readlink -f /etc/nginx/sites-enabled/default)" == /etc/nginx/sites-available/default ]]; then
    unlink /etc/nginx/sites-enabled/default
fi
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo "Checking Nginx to application-server connectivity..."
curl --fail --silent --show-error --max-time 15 "http://$APP_HOST:$APP_PORT/" > /dev/null
curl --fail --silent --show-error --max-time 15 "http://127.0.0.1/" > /dev/null
echo "Web tier deployed and application upstream is reachable."
echo "Configure HTTPS before serving customer traffic."
