#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the private Ubuntu EC2 from a checkout of this repository.
# CONFIG_FILE must contain SECRET_KEY, DB_HOST, DB_USER, DB_PASSWORD,
# DB_NAME=ecommerce_db, and DB_SSL_CA. The Aurora application user must exist.
if [[ ${EUID} -ne 0 ]]; then echo "Run as root (sudo)." >&2; exit 1; fi
SOURCE_DIR="${SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_FILE="${CONFIG_FILE:-/etc/shopzy/shopzy.env}"
[[ -f "$SOURCE_DIR/app.py" && -f "$SOURCE_DIR/db.sql" && -f "$SOURCE_DIR/order_worker.py" ]] || { echo "Missing repository files in SOURCE_DIR" >&2; exit 1; }
[[ -f "$CONFIG_FILE" ]] || { echo "Create CONFIG_FILE from .env.example before running: $CONFIG_FILE" >&2; exit 1; }
# The configuration file is supplied by the operator and must be trusted.
set -a
# shellcheck disable=SC1090
source "$CONFIG_FILE"
set +a
: "${SECRET_KEY:?Set SECRET_KEY in CONFIG_FILE}"
: "${DB_HOST:?Set DB_HOST to the Aurora writer endpoint}"
: "${DB_USER:?Set DB_USER in CONFIG_FILE}"
: "${DB_PASSWORD:?Set DB_PASSWORD in CONFIG_FILE}"
: "${DB_SSL_CA:?Set DB_SSL_CA to the RDS CA bundle path}"
DB_PORT="${DB_PORT:-3306}"
DB_NAME="${DB_NAME:-ecommerce_db}"
[[ "$DB_NAME" == ecommerce_db ]] || { echo "db.sql creates ecommerce_db; set DB_NAME=ecommerce_db." >&2; exit 1; }
[[ "$DB_PORT" =~ ^[0-9]+$ ]] && (( DB_PORT >= 1 && DB_PORT <= 65535 )) || { echo "Invalid DB_PORT" >&2; exit 1; }
[[ "$(stat -c %a "$CONFIG_FILE")" == 600 ]] || { echo "Set CONFIG_FILE mode 600 before running." >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y python3 python3-venv python3-pip mariadb-client ca-certificates curl
if [[ ! -f "$DB_SSL_CA" ]]; then
    install -d -m 0755 "$(dirname "$DB_SSL_CA")"
    ca_tmp=$(mktemp)
    trap 'rm -f "$ca_tmp"' EXIT
    curl --fail --silent --show-error --location https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o "$ca_tmp"
    install -m 0644 "$ca_tmp" "$DB_SSL_CA"
fi

echo "Checking Aurora and whether the schema already exists..."
if [[ -z "${RDS_ADMIN_USER:-}" ]]; then read -r -p "Aurora administrator username: " RDS_ADMIN_USER; fi
if [[ -z "${RDS_ADMIN_PASSWORD:-}" ]]; then read -r -s -p "Aurora administrator password: " RDS_ADMIN_PASSWORD; echo; fi
: "${RDS_ADMIN_USER:?Aurora administrator username required}"
: "${RDS_ADMIN_PASSWORD:?Aurora administrator password required}"
admin_mysql=(mariadb --host="$DB_HOST" --port="$DB_PORT" --user="$RDS_ADMIN_USER" --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
table_count=$(MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ecommerce_db'")
if [[ "$table_count" == 0 ]]; then
    MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" < "$SOURCE_DIR/db.sql"
    echo "Imported db.sql into Aurora MySQL."
else
    echo "Existing ecommerce_db tables detected; skipping the seed import."
fi
unset RDS_ADMIN_PASSWORD
app_mysql=(mariadb --host="$DB_HOST" --port="$DB_PORT" --user="$DB_USER" --database="$DB_NAME" --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="SELECT 1" | grep -qx 1 || { echo "Application database user cannot connect. Create/grant this user on Aurora." >&2; exit 1; }

id shopzy &>/dev/null || useradd --system --home /opt/shopzy --shell /usr/sbin/nologin shopzy
install -d -m 0755 -o shopzy -g shopzy /opt/shopzy
cp -a "$SOURCE_DIR/app.py" "$SOURCE_DIR/order_worker.py" "$SOURCE_DIR/requirements.txt" /opt/shopzy/
cp -a "$SOURCE_DIR/templates" "$SOURCE_DIR/static" /opt/shopzy/
python3 -m venv /opt/shopzy/venv
/opt/shopzy/venv/bin/pip install --requirement /opt/shopzy/requirements.txt
install -d -m 0700 /etc/shopzy
if [[ "$CONFIG_FILE" != /etc/shopzy/shopzy.env ]]; then
    install -m 0600 "$CONFIG_FILE" /etc/shopzy/shopzy.env
fi
install -m 0644 "$SOURCE_DIR/deploy/shopzy-web.service" /etc/systemd/system/shopzy-web.service
install -m 0644 "$SOURCE_DIR/deploy/shopzy-orders.service" /etc/systemd/system/shopzy-orders.service
systemctl daemon-reload
systemctl enable --now shopzy-web shopzy-orders
systemctl restart shopzy-web shopzy-orders
systemctl is-active --quiet shopzy-web
systemctl is-active --quiet shopzy-orders
curl --fail --silent --show-error --max-time 15 http://127.0.0.1:8000/ > /dev/null
echo "Application tier deployed; Gunicorn reaches Aurora."
echo "Allow port 8000 only from the Nginx server security group."
