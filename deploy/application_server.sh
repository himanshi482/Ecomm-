#!/usr/bin/env bash
set -Eeuo pipefail

# Run on the application EC2 from a checkout of this repository.
[[ ${EUID} -eq 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ -r /dev/tty ]] || { echo "An interactive terminal is required." >&2; exit 1; }
SOURCE_DIR="${SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ENV_FILE=/etc/shopzy/shopzy.env
[[ -f "$SOURCE_DIR/app.py" && -f "$SOURCE_DIR/db.sql" && -f "$SOURCE_DIR/order_worker.py" ]] || { echo "Run from a complete repository checkout." >&2; exit 1; }

# Update SMTP for an already deployed app without touching RDS schema or packages.
if [[ "${1:-}" == "--configure-smtp" ]]; then
    [[ -f "$ENV_FILE" ]] || { echo "Deploy the application first; $ENV_FILE is missing." >&2; exit 1; }
    [[ "$(stat -c %a "$ENV_FILE")" == 600 ]] || { echo "$ENV_FILE must have mode 600." >&2; exit 1; }
    read -r -s -p "Hostinger mailbox SMTP password (input hidden): " smtp_password < /dev/tty
    echo
    [[ -n "$smtp_password" && "$smtp_password" != *apt-get update
apt-get install -y python3 python3-venv python3-pip mariadb-client ca-certificates curl openssl

if [[ -f "$ENV_FILE" ]]; then
    [[ "$(stat -c %a "$ENV_FILE")" == 600 ]] || { echo "$ENV_FILE must have mode 600." >&2; exit 1; }
    echo "Reusing existing application configuration at $ENV_FILE."
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
else
    read -r -p "RDS MySQL instance endpoint (or Aurora writer endpoint): " DB_HOST < /dev/tty
    read -r -p "Application DB username [shopzy_app]: " DB_USER < /dev/tty
    DB_USER="${DB_USER:-shopzy_app}"
    DB_PASSWORD=$(openssl rand -hex 24)
    SECRET_KEY=$(openssl rand -hex 32)
    DB_PORT=3306
    DB_NAME=ecommerce_db
    DB_SSL_CA=/etc/ssl/certs/global-bundle.pem
    SESSION_COOKIE_SECURE=true
    # SMTP credentials are configured separately for website OTP delivery.
    MAIL_SERVER=smtp.hostinger.com
    MAIL_PORT=587
    MAIL_USERNAME=
    MAIL_PASSWORD=
    MAIL_SENDER_NAME=ShopZy
fi

[[ "${DB_HOST:-}" =~ ^[A-Za-z0-9.-]+$ && "$DB_HOST" == *.* ]] || { echo "Invalid RDS MySQL endpoint." >&2; exit 1; }
[[ "${DB_USER:-}" =~ ^[A-Za-z0-9_]+$ ]] || { echo "DB username must use letters, digits, or underscore." >&2; exit 1; }
[[ "${DB_PASSWORD:-}" =~ ^[A-Fa-f0-9]+$ && "${SECRET_KEY:-}" =~ ^[A-Fa-f0-9]+$ ]] || { echo "Invalid saved secrets." >&2; exit 1; }
[[ "${DB_NAME:-}" == ecommerce_db && "${DB_PORT:-}" == 3306 && "${DB_SSL_CA:-}" == /etc/ssl/certs/global-bundle.pem ]] || { echo "Unexpected saved database settings." >&2; exit 1; }

if [[ ! -f "$DB_SSL_CA" ]]; then
    ca_tmp=$(mktemp)
    trap 'rm -f "$ca_tmp"' EXIT
    curl -fsSL https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o "$ca_tmp"
    install -m 0644 "$ca_tmp" "$DB_SSL_CA"
fi

read -r -p "RDS MySQL administrator username: " RDS_ADMIN_USER < /dev/tty
read -r -s -p "RDS MySQL administrator password (input hidden): " RDS_ADMIN_PASSWORD < /dev/tty
echo
[[ "$RDS_ADMIN_USER" =~ ^[A-Za-z0-9_]+$ && -n "$RDS_ADMIN_PASSWORD" ]] || { echo "Administrator credentials are required." >&2; exit 1; }

admin_mysql=(mariadb --host="$DB_HOST" --port=3306 --user="$RDS_ADMIN_USER" --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="CREATE DATABASE IF NOT EXISTS ecommerce_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="CREATE USER IF NOT EXISTS '$DB_USER'@'%' IDENTIFIED BY '$DB_PASSWORD'; ALTER USER '$DB_USER'@'%' IDENTIFIED BY '$DB_PASSWORD'; GRANT SELECT, INSERT, UPDATE, DELETE ON ecommerce_db.* TO '$DB_USER'@'%';"
table_count=$(MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ecommerce_db'")
if [[ "$table_count" == 0 ]]; then
    MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" < "$SOURCE_DIR/db.sql"
    echo "Imported the ShopZy schema and seed data."
else
    echo "Existing tables detected; skipped the seed import."
fi
unset RDS_ADMIN_PASSWORD
app_mysql=(mariadb --host="$DB_HOST" --port=3306 --user="$DB_USER" --database=ecommerce_db --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="SELECT 1" | grep -qx 1
required_tables=$(MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ecommerce_db' AND table_name IN ('users','otp_codes','products','orders')")
[[ "$required_tables" == 4 ]] || { echo "The RDS MySQL schema is incomplete." >&2; exit 1; }

install -d -m 0700 /etc/shopzy
if [[ ! -f "$ENV_FILE" ]]; then
    previous_umask=$(umask)
    umask 077
    cat > "$ENV_FILE" <<EOF
SECRET_KEY=$SECRET_KEY
DB_HOST=$DB_HOST
DB_PORT=3306
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD
DB_NAME=ecommerce_db
DB_SSL_CA=$DB_SSL_CA
SESSION_COOKIE_SECURE=true
MAIL_SERVER=smtp.hostinger.com
MAIL_PORT=587
MAIL_USERNAME=$MAIL_USERNAME
MAIL_PASSWORD=$MAIL_PASSWORD
MAIL_SENDER_NAME=ShopZy
EOF
    chmod 600 "$ENV_FILE"
    umask "$previous_umask"
fi

id shopzy &>/dev/null || useradd --system --home /opt/shopzy --shell /usr/sbin/nologin shopzy
install -d -m 0755 -o shopzy -g shopzy /opt/shopzy
cp -a "$SOURCE_DIR/app.py" "$SOURCE_DIR/order_worker.py" "$SOURCE_DIR/requirements.txt" /opt/shopzy/
cp -a "$SOURCE_DIR/templates" "$SOURCE_DIR/static" /opt/shopzy/
python3 -m venv /opt/shopzy/venv
/opt/shopzy/venv/bin/pip install --requirement /opt/shopzy/requirements.txt
# Existing installs may have inherited a restrictive umask. The service user
# must be able to traverse the venv and execute its Python and Gunicorn files.
chmod -R a+rX /opt/shopzy/venv
install -m 0644 "$SOURCE_DIR/deploy/shopzy-web.service" /etc/systemd/system/shopzy-web.service
install -m 0644 "$SOURCE_DIR/deploy/shopzy-orders.service" /etc/systemd/system/shopzy-orders.service
systemctl daemon-reload
systemctl enable shopzy-web shopzy-orders
systemctl restart shopzy-web shopzy-orders
systemctl is-active --quiet shopzy-web
systemctl is-active --quiet shopzy-orders
curl -fsS --max-time 15 http://127.0.0.1:8000/ > /dev/null

echo "Application deployed. Gunicorn is listening on port 8000."
echo "Run sudo bash deploy/application_server.sh --configure-smtp to set Hostinger SMTP for login OTP."
\n'* ]] || { echo "A nonempty one-line SMTP password is required." >&2; exit 1; }
    export SHOPZY_SMTP_PASSWORD="$smtp_password"
    if ! python3 - <<'PY'
import os, smtplib, ssl, sys
try:
    with smtplib.SMTP("smtp.hostinger.com", 587, timeout=15) as server:
        server.starttls(context=ssl.create_default_context())
        server.login("zohodesk@weltsphere.com", os.environ["SHOPZY_SMTP_PASSWORD"])
except Exception as exc:
    print(f"Hostinger SMTP authentication failed: {exc}", file=sys.stderr)
    sys.exit(1)
PY
    then
        unset SHOPZY_SMTP_PASSWORD smtp_password
        exit 1
    fi
    python3 - "$ENV_FILE" <<'PY'
import os, pathlib, shlex, sys
path = pathlib.Path(sys.argv[1])
settings = {
    "MAIL_SERVER": "smtp.hostinger.com",
    "MAIL_PORT": "587",
    "MAIL_USERNAME": "zohodesk@weltsphere.com",
    "MAIL_PASSWORD": os.environ["SHOPZY_SMTP_PASSWORD"],
    "MAIL_SENDER_NAME": "ShopZy",
}
lines = [line for line in path.read_text().splitlines()
         if line.split("=", 1)[0] not in settings]
lines += [f"{key}={shlex.quote(value)}" for key, value in settings.items()]
with path.open("w") as out:
    out.write("\n".join(lines) + "\n")
os.chmod(path, 0o600)
PY
    unset SHOPZY_SMTP_PASSWORD smtp_password
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
    app_mysql=(mariadb --host="$DB_HOST" --port="${DB_PORT:-3306}" --user="$DB_USER" --database="$DB_NAME" --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
    admin_rows=$(MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="UPDATE users SET is_admin=TRUE WHERE email='zohodesk@weltsphere.com'; SELECT COUNT(*) FROM users WHERE email='zohodesk@weltsphere.com' AND is_admin=TRUE")
    systemctl restart shopzy-web
    systemctl is-active --quiet shopzy-web
    if [[ "$admin_rows" == 1 ]]; then
        echo "Hostinger SMTP configured; zohodesk@weltsphere.com has admin access."
    else
        echo "Hostinger SMTP configured. No account exists for zohodesk@weltsphere.com yet. Sign up with that email, then rerun --configure-smtp to grant admin access."
    fi
    echo "Request a login OTP from the website to verify delivery."
    exit 0
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y python3 python3-venv python3-pip mariadb-client ca-certificates curl openssl

if [[ -f "$ENV_FILE" ]]; then
    [[ "$(stat -c %a "$ENV_FILE")" == 600 ]] || { echo "$ENV_FILE must have mode 600." >&2; exit 1; }
    echo "Reusing existing application configuration at $ENV_FILE."
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
else
    read -r -p "RDS MySQL instance endpoint (or Aurora writer endpoint): " DB_HOST < /dev/tty
    read -r -p "Application DB username [shopzy_app]: " DB_USER < /dev/tty
    DB_USER="${DB_USER:-shopzy_app}"
    DB_PASSWORD=$(openssl rand -hex 24)
    SECRET_KEY=$(openssl rand -hex 32)
    DB_PORT=3306
    DB_NAME=ecommerce_db
    DB_SSL_CA=/etc/ssl/certs/global-bundle.pem
    SESSION_COOKIE_SECURE=true
    # SMTP credentials are configured separately for website OTP delivery.
    MAIL_SERVER=smtp.hostinger.com
    MAIL_PORT=587
    MAIL_USERNAME=
    MAIL_PASSWORD=
    MAIL_SENDER_NAME=ShopZy
fi

[[ "${DB_HOST:-}" =~ ^[A-Za-z0-9.-]+$ && "$DB_HOST" == *.* ]] || { echo "Invalid RDS MySQL endpoint." >&2; exit 1; }
[[ "${DB_USER:-}" =~ ^[A-Za-z0-9_]+$ ]] || { echo "DB username must use letters, digits, or underscore." >&2; exit 1; }
[[ "${DB_PASSWORD:-}" =~ ^[A-Fa-f0-9]+$ && "${SECRET_KEY:-}" =~ ^[A-Fa-f0-9]+$ ]] || { echo "Invalid saved secrets." >&2; exit 1; }
[[ "${DB_NAME:-}" == ecommerce_db && "${DB_PORT:-}" == 3306 && "${DB_SSL_CA:-}" == /etc/ssl/certs/global-bundle.pem ]] || { echo "Unexpected saved database settings." >&2; exit 1; }

if [[ ! -f "$DB_SSL_CA" ]]; then
    ca_tmp=$(mktemp)
    trap 'rm -f "$ca_tmp"' EXIT
    curl -fsSL https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o "$ca_tmp"
    install -m 0644 "$ca_tmp" "$DB_SSL_CA"
fi

read -r -p "RDS MySQL administrator username: " RDS_ADMIN_USER < /dev/tty
read -r -s -p "RDS MySQL administrator password (input hidden): " RDS_ADMIN_PASSWORD < /dev/tty
echo
[[ "$RDS_ADMIN_USER" =~ ^[A-Za-z0-9_]+$ && -n "$RDS_ADMIN_PASSWORD" ]] || { echo "Administrator credentials are required." >&2; exit 1; }

admin_mysql=(mariadb --host="$DB_HOST" --port=3306 --user="$RDS_ADMIN_USER" --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="CREATE DATABASE IF NOT EXISTS ecommerce_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="CREATE USER IF NOT EXISTS '$DB_USER'@'%' IDENTIFIED BY '$DB_PASSWORD'; ALTER USER '$DB_USER'@'%' IDENTIFIED BY '$DB_PASSWORD'; GRANT SELECT, INSERT, UPDATE, DELETE ON ecommerce_db.* TO '$DB_USER'@'%';"
table_count=$(MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ecommerce_db'")
if [[ "$table_count" == 0 ]]; then
    MYSQL_PWD="$RDS_ADMIN_PASSWORD" "${admin_mysql[@]}" < "$SOURCE_DIR/db.sql"
    echo "Imported the ShopZy schema and seed data."
else
    echo "Existing tables detected; skipped the seed import."
fi
unset RDS_ADMIN_PASSWORD
app_mysql=(mariadb --host="$DB_HOST" --port=3306 --user="$DB_USER" --database=ecommerce_db --ssl-ca="$DB_SSL_CA" --ssl-verify-server-cert --batch --skip-column-names)
MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="SELECT 1" | grep -qx 1
required_tables=$(MYSQL_PWD="$DB_PASSWORD" "${app_mysql[@]}" --execute="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='ecommerce_db' AND table_name IN ('users','otp_codes','products','orders')")
[[ "$required_tables" == 4 ]] || { echo "The RDS MySQL schema is incomplete." >&2; exit 1; }

install -d -m 0700 /etc/shopzy
if [[ ! -f "$ENV_FILE" ]]; then
    previous_umask=$(umask)
    umask 077
    cat > "$ENV_FILE" <<EOF
SECRET_KEY=$SECRET_KEY
DB_HOST=$DB_HOST
DB_PORT=3306
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD
DB_NAME=ecommerce_db
DB_SSL_CA=$DB_SSL_CA
SESSION_COOKIE_SECURE=true
MAIL_SERVER=smtp.hostinger.com
MAIL_PORT=587
MAIL_USERNAME=$MAIL_USERNAME
MAIL_PASSWORD=$MAIL_PASSWORD
MAIL_SENDER_NAME=ShopZy
EOF
    chmod 600 "$ENV_FILE"
    umask "$previous_umask"
fi

id shopzy &>/dev/null || useradd --system --home /opt/shopzy --shell /usr/sbin/nologin shopzy
install -d -m 0755 -o shopzy -g shopzy /opt/shopzy
cp -a "$SOURCE_DIR/app.py" "$SOURCE_DIR/order_worker.py" "$SOURCE_DIR/requirements.txt" /opt/shopzy/
cp -a "$SOURCE_DIR/templates" "$SOURCE_DIR/static" /opt/shopzy/
python3 -m venv /opt/shopzy/venv
/opt/shopzy/venv/bin/pip install --requirement /opt/shopzy/requirements.txt
# Existing installs may have inherited a restrictive umask. The service user
# must be able to traverse the venv and execute its Python and Gunicorn files.
chmod -R a+rX /opt/shopzy/venv
install -m 0644 "$SOURCE_DIR/deploy/shopzy-web.service" /etc/systemd/system/shopzy-web.service
install -m 0644 "$SOURCE_DIR/deploy/shopzy-orders.service" /etc/systemd/system/shopzy-orders.service
systemctl daemon-reload
systemctl enable shopzy-web shopzy-orders
systemctl restart shopzy-web shopzy-orders
systemctl is-active --quiet shopzy-web
systemctl is-active --quiet shopzy-orders
curl -fsS --max-time 15 http://127.0.0.1:8000/ > /dev/null

echo "Application deployed. Gunicorn is listening on port 8000."
echo "Configure SMTP credentials in /etc/shopzy/shopzy.env and restart shopzy-web before using email OTP."
