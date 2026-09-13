#!/usr/bin/env python3
"""Create or update the ShopZy administrator without putting its password in Git."""
import os
import sys

import mysql.connector
from werkzeug.security import generate_password_hash

email = os.environ["SHOPZY_ADMIN_EMAIL"].strip().lower()
password = os.environ["SHOPZY_ADMIN_PASSWORD"]
if not email or not password:
    raise SystemExit("Admin email and password are required.")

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

db = mysql.connector.connect(**config)
try:
    cursor = db.cursor()
    cursor.execute("SELECT id FROM users WHERE email=%s", (email,))
    row = cursor.fetchone()
    password_hash = generate_password_hash(password)
    if row:
        cursor.execute(
            "UPDATE users SET password=%s, is_admin=TRUE WHERE id=%s",
            (password_hash, row[0]),
        )
        action = "updated"
    else:
        username = "shopzy_admin"
        cursor.execute("SELECT id FROM users WHERE username=%s", (username,))
        if cursor.fetchone():
            import secrets
            username += "_" + secrets.token_hex(4)
        cursor.execute(
            "INSERT INTO users (username, email, password, is_admin) "
            "VALUES (%s, %s, %s, TRUE)",
            (username, email, password_hash),
        )
        action = "created"
    db.commit()
    print(f"ShopZy admin account {action} for {email}.")
finally:
    db.close()
