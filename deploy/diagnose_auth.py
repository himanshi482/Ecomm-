#!/usr/bin/env python3
"""Read-only RDS and local Flask authentication diagnostics; never prints secrets."""
import os
import pathlib
import subprocess
import sys

import mysql.connector
from werkzeug.security import check_password_hash

email = os.environ.get("SHOPZY_ADMIN_EMAIL", "zohodesk@weltsphere.com").strip().lower()
password = os.environ.get("SHOPZY_ADMIN_PASSWORD", "")
if not password:
    raise SystemExit("Admin password was not supplied.")

config = {
    "host": os.environ["DB_HOST"],
    "port": int(os.environ.get("DB_PORT", "3306")),
    "user": os.environ["DB_USER"],
    "password": os.environ["DB_PASSWORD"],
    "database": os.environ["DB_NAME"],
}
if os.environ.get("DB_SSL_CA"):
    config.update(
        ssl_ca=os.environ["DB_SSL_CA"],
        ssl_verify_cert=True,
        ssl_verify_identity=True,
    )

print(f"Configured RDS: {config['host']}:{config['port']}/{config['database']}")
print(f"Configured DB user: {config['user']}")
try:
    db = mysql.connector.connect(**config)
except Exception as exc:
    raise SystemExit(f"RDS connection failed: {type(exc).__name__}: {exc}")

try:
    cur = db.cursor()
    cur.execute("SELECT DATABASE()")
    print(f"Connected database: {cur.fetchone()[0]}")
    cur.execute("SHOW STATUS LIKE 'Ssl_cipher'")
    tls = cur.fetchone()
    print(f"RDS TLS: {'on' if tls and tls[1] else 'off'}")
    cur.execute(
        "SELECT table_name FROM information_schema.tables "
        "WHERE table_schema=DATABASE() AND table_name IN "
        "('users','vendors','otp_codes','products','orders')"
    )
    tables = {row[0] for row in cur.fetchall()}
    print("Required tables: " + ", ".join(
        f"{name}={'yes' if name in tables else 'NO'}"
        for name in ("users", "vendors", "otp_codes", "products", "orders")
    ))
    if "users" not in tables or "vendors" not in tables:
        raise SystemExit("RDS schema is incomplete; inspect the database before changing accounts.")
    cur.execute("SELECT id, username, password, is_admin FROM users WHERE LOWER(email)=%s", (email,))
    user = cur.fetchone()
    if user:
        print(f"Admin row: found (id={user[0]}, username={user[1]}, is_admin={bool(user[3])})")
        print(f"Admin password hash verifies: {check_password_hash(user[2], password)}")
    else:
        print("Admin row: MISSING")
    cur.execute("SELECT COUNT(*), SUM(is_approved=FALSE) FROM vendors")
    vendor_total, vendor_pending = cur.fetchone()
    print(f"Vendor rows: {vendor_total}; pending approval: {vendor_pending or 0}")
finally:
    db.close()

try:
    pid_text = subprocess.check_output(
        ["systemctl", "show", "--property=MainPID", "--value", "shopzy-web"],
        text=True,
    ).strip()
    pid = int(pid_text) or None
except (OSError, ValueError, subprocess.CalledProcessError):
    pid = None
if pid:
    try:
        pairs = pathlib.Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
        running = dict(item.split(b"=", 1) for item in pairs if b"=" in item)
        same = (
            running.get(b"DB_HOST") == config["host"].encode()
            and running.get(b"DB_NAME") == config["database"].encode()
        )
        print(f"Running app uses configured RDS: {same}")
    except OSError:
        print("Running app RDS settings: could not inspect process")

sys.path.insert(0, "/opt/shopzy")
try:
    from app import app
    with app.test_client() as client:
        response = client.post(
            "/login",
            data={"mode": "password", "identifier": email, "password": password},
            follow_redirects=False,
            environ_overrides={"wsgi.url_scheme": "https"},
        )
        print(f"Local admin login: HTTP {response.status_code}, redirect {response.headers.get('Location', '-')}")
        if response.headers.get("Location", "").endswith("/admin"):
            dashboard = client.get("/admin", environ_overrides={"wsgi.url_scheme": "https"})
            print(f"Local admin dashboard: HTTP {dashboard.status_code}")
except Exception as exc:
    print(f"Local Flask check failed: {type(exc).__name__}: {exc}")
    raise
