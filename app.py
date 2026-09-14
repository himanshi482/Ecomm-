import os
import random
import smtplib
import ssl
import string
import time
from datetime import datetime, timedelta
from email.mime.text import MIMEText
from functools import wraps

import mysql.connector
import mysql.connector.pooling
from flask import Flask, render_template, request, redirect, url_for, session, flash, jsonify, send_file
from werkzeug.security import generate_password_hash, check_password_hash
from dotenv import load_dotenv
from werkzeug.middleware.proxy_fix import ProxyFix
from reportlab.lib.pagesizes import A4
from reportlab.lib import colors
from reportlab.lib.units import mm
from reportlab.platypus import SimpleDocTemplate, Table, TableStyle, Paragraph, Spacer
from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
import io

load_dotenv()

app = Flask(__name__)
app.secret_key = os.environ["SECRET_KEY"]
# Trust the single Nginx proxy so secure cookies and generated URLs use HTTPS.
app.wsgi_app = ProxyFix(app.wsgi_app, x_for=1, x_proto=1)

DB_CONFIG = {
    "host": os.environ["DB_HOST"],
    "port": int(os.environ.get("DB_PORT", "3306")),
    "user": os.environ["DB_USER"],
    "password": os.environ["DB_PASSWORD"],
    "database": os.environ["DB_NAME"],
}
if os.environ.get("DB_SSL_CA"):
    DB_CONFIG.update(
        ssl_ca=os.environ["DB_SSL_CA"],
        ssl_verify_cert=True,
        ssl_verify_identity=True,
    )
app.config["SESSION_COOKIE_SECURE"] = os.environ.get("SESSION_COOKIE_SECURE", "true").lower() == "true"

MAIL_CONFIG = {
    "server": os.environ.get("MAIL_SERVER", "smtp.hostinger.com"),
    "port": int(os.environ.get("MAIL_PORT", 465)),
    "username": os.environ.get("MAIL_USERNAME", ""),
    "password": os.environ.get("MAIL_PASSWORD", ""),
    "sender_name": os.environ.get("MAIL_SENDER_NAME", "ShopZy"),
}


def send_email(to_email, subject, body):
    """Send a plain-text OTP through the configured SMTP provider."""
    if not MAIL_CONFIG["username"] or not MAIL_CONFIG["password"]:
        print("[MAIL NOT CONFIGURED] SMTP credentials are missing; email was not sent.")
        return False
    msg = MIMEText(body)
    msg["Subject"] = subject
    msg["From"] = f'{MAIL_CONFIG["sender_name"]} <{MAIL_CONFIG["username"]}>'
    msg["To"] = to_email
    try:
        if MAIL_CONFIG["port"] == 465:
            connection = smtplib.SMTP_SSL(
                MAIL_CONFIG["server"], MAIL_CONFIG["port"],
                timeout=15, context=ssl.create_default_context(),
            )
        else:
            connection = smtplib.SMTP(MAIL_CONFIG["server"], MAIL_CONFIG["port"], timeout=15)
        with connection as server:
            if MAIL_CONFIG["port"] != 465:
                server.starttls(context=ssl.create_default_context())
            server.login(MAIL_CONFIG["username"], MAIL_CONFIG["password"])
            server.sendmail(MAIL_CONFIG["username"], [to_email], msg.as_string())
        return True
    except Exception as e:
        print(f"[MAIL ERROR] Could not send to {to_email}: {e}")
        return False


DB_POOL = mysql.connector.pooling.MySQLConnectionPool(
    pool_name="techmspire_pool",
    pool_size=10,
    **DB_CONFIG,
)


def get_db():
    return DB_POOL.get_connection()


# ---------------------------------------------------------------
# Automated order tracking — moves orders through
# Placed -> Shipped -> Delivered on their own, no admin click needed.
# Demo speed: each step advances 2 minutes after the previous one.
# ---------------------------------------------------------------
ORDER_STEP_SECONDS = 120  # 2 minutes per step, for a fast live demo


def _advance_step(db, from_status, to_status):
    cur = db.cursor(dictionary=True)
    cur.execute(
        """SELECT o.id FROM orders o
           JOIN order_tracking t ON t.order_id = o.id AND t.status = %s
           WHERE o.status = %s AND t.changed_at <= NOW() - INTERVAL %s SECOND""",
        (from_status, from_status, ORDER_STEP_SECONDS),
    )
    rows = cur.fetchall()
    cur.close()
    if not rows:
        return
    cur2 = db.cursor()
    for row in rows:
        cur2.execute("UPDATE orders SET status=%s WHERE id=%s", (to_status, row["id"]))
        cur2.execute("INSERT INTO order_tracking (order_id, status) VALUES (%s, %s)", (row["id"], to_status))
    db.commit()
    cur2.close()


def run_order_progression():
    """Run in a dedicated worker. A database lock prevents duplicate jobs."""
    while True:
        db = None
        lock_acquired = False
        try:
            db = get_db()
            cur = db.cursor()
            cur.execute("SELECT GET_LOCK('shopzy_order_progression', 0)")
            lock_acquired = cur.fetchone()[0] == 1
            cur.close()
            if lock_acquired:
                _advance_step(db, "Placed", "Shipped")
                _advance_step(db, "Shipped", "Delivered")
        except Exception as e:
            print(f"[ORDER TRACKING] scheduler error: {e}")
        finally:
            if db is not None:
                try:
                    if lock_acquired:
                        cur = db.cursor()
                        try:
                            cur.execute("SELECT RELEASE_LOCK('shopzy_order_progression')")
                            cur.fetchone()  # Consume the result before closing this cursor.
                        finally:
                            cur.close()
                except Exception as e:
                    print(f"[ORDER TRACKING] lock release error: {e}")
                finally:
                    try:
                        db.close()
                    except Exception as e:
                        print(f"[ORDER TRACKING] connection close error: {e}")
        time.sleep(20)


def login_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        if not session.get("user_id"):
            if request.path.startswith("/api/"):
                return jsonify({"error": "login required"}), 401
            flash("Please login to continue", "error")
            return redirect(url_for("login"))
        return f(*args, **kwargs)
    return wrapper


def admin_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        if not session.get("user_id"):
            flash("Please login to continue", "error")
            return redirect(url_for("login"))
        if not session.get("is_admin"):
            flash("Admin access only.", "error")
            return redirect(url_for("home"))
        return f(*args, **kwargs)
    return wrapper


def vendor_required(f):
    @wraps(f)
    def wrapper(*args, **kwargs):
        if not session.get("vendor_id"):
            flash("Please login as a vendor to continue", "error")
            return redirect(url_for("vendor_login"))
        if not session.get("vendor_approved"):
            flash("Your vendor account is pending admin approval.", "error")
            return redirect(url_for("vendor_login"))
        return f(*args, **kwargs)
    return wrapper


def get_cart_count():
    if not session.get("user_id"):
        return 0
    db = get_db()
    cur = db.cursor()
    cur.execute("SELECT COALESCE(SUM(quantity),0) FROM cart WHERE user_id=%s", (session["user_id"],))
    count = cur.fetchone()[0]
    cur.close(); db.close()
    return count


def get_wishlist_ids():
    if not session.get("user_id"):
        return set()
    db = get_db()
    cur = db.cursor()
    cur.execute("SELECT product_id FROM wishlist WHERE user_id=%s", (session["user_id"],))
    ids = {row[0] for row in cur.fetchall()}
    cur.close(); db.close()
    return ids


@app.context_processor
def inject_cart_count():
    return {"cart_count": get_cart_count(), "wishlist_ids": get_wishlist_ids()}


# ---------------------------------------------------------------
# Storefront pages
# ---------------------------------------------------------------
@app.route("/")
def home():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM products WHERE is_bestseller=TRUE LIMIT 8")
    bestsellers = cur.fetchall()
    cur.execute("SELECT * FROM products ORDER BY created_at DESC LIMIT 8")
    new_arrivals = cur.fetchall()
    cur.execute("SELECT name FROM categories")
    categories = [r["name"] for r in cur.fetchall()]

    recently_viewed = []
    viewed_ids = session.get("recently_viewed", [])
    if viewed_ids:
        placeholders = ",".join(["%s"] * len(viewed_ids))
        cur.execute(f"SELECT * FROM products WHERE id IN ({placeholders})", tuple(viewed_ids))
        rows = {r["id"]: r for r in cur.fetchall()}
        recently_viewed = [rows[i] for i in viewed_ids if i in rows]

    cur.close(); db.close()
    return render_template("home.html", bestsellers=bestsellers, new_arrivals=new_arrivals,
                            categories=categories, recently_viewed=recently_viewed)


@app.route("/products")
def products():
    query = request.args.get("q", "").strip()
    category = request.args.get("category", "").strip()
    sort = request.args.get("sort", "").strip()
    db = get_db()
    cur = db.cursor(dictionary=True)
    sql = "SELECT * FROM products WHERE 1=1"
    params = []
    if query:
        sql += " AND name LIKE %s"
        params.append(f"%{query}%")
    if category:
        sql += " AND category = %s"
        params.append(category)
    sort_map = {
        "price_asc": " ORDER BY price ASC",
        "price_desc": " ORDER BY price DESC",
        "rating": " ORDER BY rating DESC",
    }
    sql += sort_map.get(sort, " ORDER BY created_at DESC")
    cur.execute(sql, params)
    product_list = cur.fetchall()
    cur.execute("SELECT name FROM categories")
    categories = [r["name"] for r in cur.fetchall()]

    deals, trending = [], []
    if category:
        cur.execute(
            """SELECT *, ROUND(100 - (price / mrp * 100)) AS discount_pct FROM products
               WHERE category=%s AND mrp IS NOT NULL AND mrp > price
               ORDER BY discount_pct DESC LIMIT 8""",
            (category,),
        )
        deals = cur.fetchall()
        cur.execute(
            """SELECT p.*, COALESCE(SUM(oi.quantity), 0) AS units_sold FROM products p
               LEFT JOIN order_items oi ON oi.product_id = p.id
               WHERE p.category=%s
               GROUP BY p.id ORDER BY units_sold DESC, p.view_count DESC LIMIT 8""",
            (category,),
        )
        trending = cur.fetchall()

    cur.close(); db.close()
    return render_template("products.html", products=product_list, categories=categories, query=query,
                            category=category, sort=sort, deals=deals, trending=trending)


@app.route("/product/<int:product_id>")
def product_detail(product_id):
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM products WHERE id=%s", (product_id,))
    product = cur.fetchone()
    if not product:
        cur.close(); db.close()
        flash("Product not found", "error")
        return redirect(url_for("products"))
    cur.execute(
        """SELECT r.*, u.username FROM reviews r JOIN users u ON u.id = r.user_id
           WHERE r.product_id = %s ORDER BY r.created_at DESC""",
        (product_id,),
    )
    reviews = cur.fetchall()
    cur.execute(
        "SELECT * FROM products WHERE category=%s AND id != %s LIMIT 4",
        (product["category"], product_id),
    )
    related = cur.fetchall()
    vendor = None
    if product.get("vendor_id"):
        cur.execute("SELECT business_name FROM vendors WHERE id=%s", (product["vendor_id"],))
        vendor = cur.fetchone()
    cur2 = db.cursor()
    cur2.execute("UPDATE products SET view_count = view_count + 1 WHERE id=%s", (product_id,))
    db.commit(); cur2.close()
    cur.close(); db.close()
    features = [f.strip() for f in (product["features"] or "").split("|") if f.strip()]
    gallery = [g.strip() for g in (product["image_url"] or "").split("|") if g.strip()]
    if not gallery:
        gallery = ["https://via.placeholder.com/500x500?text=ShopZy"]

    # Track recently viewed (most-recent-first, capped at 8, no duplicates)
    viewed = session.get("recently_viewed", [])
    viewed = [pid for pid in viewed if pid != product_id]
    viewed.insert(0, product_id)
    session["recently_viewed"] = viewed[:8]

    return render_template("product_detail.html", product=product, reviews=reviews, features=features,
                            gallery=gallery, related=related, vendor=vendor)


@app.route("/api/product/<int:product_id>")
def api_product_quickview(product_id):
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT id, name, description, price, mrp, category, image_url, rating, rating_count, stock FROM products WHERE id=%s", (product_id,))
    product = cur.fetchone()
    cur.close(); db.close()
    if not product:
        return jsonify({"error": "not found"}), 404
    product["image_url"] = (product["image_url"] or "").split("|")[0].strip()
    for key in ("price", "mrp"):
        if product[key] is not None:
            product[key] = float(product[key])
    return jsonify(product)


@app.route("/product/<int:product_id>/review", methods=["POST"])
@login_required
def add_review(product_id):
    rating = int(request.form["rating"])
    comment = request.form.get("comment", "").strip()

    db = get_db()
    cur = db.cursor()
    cur.execute(
        "INSERT INTO reviews (product_id, user_id, rating, comment) VALUES (%s,%s,%s,%s)",
        (product_id, session["user_id"], rating, comment),
    )
    # Recalculate the product's average rating and count
    cur.execute(
        "SELECT AVG(rating), COUNT(*) FROM reviews WHERE product_id=%s", (product_id,)
    )
    avg_rating, count = cur.fetchone()
    cur.execute(
        "UPDATE products SET rating=%s, rating_count=%s WHERE id=%s",
        (round(float(avg_rating), 1), count, product_id),
    )
    db.commit(); cur.close(); db.close()
    flash("Thanks for your review!", "success")
    return redirect(url_for("product_detail", product_id=product_id))


@app.route("/cart")
def cart_page():
    return render_template("cart.html")


@app.route("/wishlist")
@login_required
def wishlist_page():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("""SELECT p.* FROM products p
                   JOIN wishlist w ON w.product_id = p.id
                   WHERE w.user_id = %s""", (session["user_id"],))
    prods = cur.fetchall()
    cur.close(); db.close()
    return render_template("wishlist.html", products=prods)


@app.route("/orders")
@login_required
def order_history():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM orders WHERE user_id=%s ORDER BY order_date DESC", (session["user_id"],))
    orders = cur.fetchall()
    timeline_steps = ["Placed", "Shipped", "Delivered"]
    for o in orders:
        if o["status"] in ("Cancelled", "Returned", "Return Requested"):
            o["timeline_index"] = -1
        else:
            o["timeline_index"] = timeline_steps.index(o["status"]) if o["status"] in timeline_steps else 0
        cur.execute(
            "SELECT status, changed_at FROM order_tracking WHERE order_id=%s ORDER BY changed_at ASC",
            (o["id"],),
        )
        o["tracking"] = {row["status"]: row["changed_at"] for row in cur.fetchall()}
        o["can_return"] = o["status"] == "Delivered"
    cur.close(); db.close()
    return render_template("order_history.html", orders=orders, timeline_steps=timeline_steps)


@app.route("/order/<int:order_id>/request-return", methods=["POST"])
@login_required
def request_return(order_id):
    reason = request.form.get("reason", "").strip()
    if not reason:
        flash("Please tell us why you're returning this order.", "error")
        return redirect(url_for("order_history"))
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM orders WHERE id=%s AND user_id=%s", (order_id, session["user_id"]))
    order = cur.fetchone()
    if not order or order["status"] != "Delivered":
        cur.close(); db.close()
        flash("Return can only be requested for delivered orders.", "error")
        return redirect(url_for("order_history"))
    cur2 = db.cursor()
    cur2.execute(
        "UPDATE orders SET status='Return Requested', return_reason=%s, return_requested_at=NOW() WHERE id=%s",
        (reason, order_id),
    )
    cur2.execute("INSERT INTO order_tracking (order_id, status) VALUES (%s, 'Return Requested')", (order_id,))
    db.commit(); cur.close(); cur2.close(); db.close()
    flash(f"Return requested for Order #{order_id}. We'll review it shortly.", "success")
    return redirect(url_for("order_history"))


@app.route("/order/<int:order_id>/invoice")
@login_required
def download_invoice(order_id):
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM orders WHERE id=%s AND user_id=%s", (order_id, session["user_id"]))
    order = cur.fetchone()
    if not order:
        cur.close(); db.close()
        flash("Order not found.", "error")
        return redirect(url_for("order_history"))
    cur.execute(
        """SELECT oi.quantity, oi.price, p.name FROM order_items oi
           JOIN products p ON p.id = oi.product_id WHERE oi.order_id=%s""",
        (order_id,),
    )
    items = cur.fetchall()
    cur.close(); db.close()

    buffer = io.BytesIO()
    doc = SimpleDocTemplate(buffer, pagesize=A4, topMargin=30*mm, bottomMargin=20*mm)
    styles = getSampleStyleSheet()
    title_style = ParagraphStyle("TitleStyle", parent=styles["Title"], textColor=colors.HexColor("#4338CA"))
    elements = [
        Paragraph("ShopZy", title_style),
        Paragraph(f"Invoice — Order #{order['id']}", styles["Heading2"]),
        Spacer(1, 10),
        Paragraph(f"Billed To: {order['name']}", styles["Normal"]),
        Paragraph(f"Delivery Address: {order['address']}", styles["Normal"]),
        Paragraph(f"Order Date: {order['order_date']}", styles["Normal"]),
        Paragraph(f"Payment Mode: {order['payment_mode']}", styles["Normal"]),
        Paragraph(f"Status: {order['status']}", styles["Normal"]),
        Paragraph(f"Estimated Delivery: {order['estimated_delivery'].strftime('%d %b %Y') if order['estimated_delivery'] else '-'}", styles["Normal"]),
        Spacer(1, 16),
    ]

    table_data = [["Product", "Qty", "Price", "Subtotal"]]
    for item in items:
        table_data.append([
            item["name"], str(item["quantity"]), f"₹{item['price']:.0f}",
            f"₹{float(item['price']) * item['quantity']:.0f}",
        ])
    table_data.append(["", "", "Subtotal", f"₹{order['subtotal']:.0f}"])
    table_data.append(["", "", "Discount", f"−₹{order['discount']:.0f}"])
    table_data.append(["", "", "Delivery", f"₹{order['delivery_charge']:.0f}"])
    table_data.append(["", "", "Total", f"₹{order['total_amount']:.0f}"])

    table = Table(table_data, colWidths=[220, 60, 100, 100])
    table.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#0F1729")),
        ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
        ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
        ("GRID", (0, 0), (-1, -5), 0.5, colors.HexColor("#E5E7EB")),
        ("FONTNAME", (2, -1), (-1, -1), "Helvetica-Bold"),
        ("LINEABOVE", (2, -1), (-1, -1), 1, colors.HexColor("#0F1729")),
        ("ALIGN", (1, 0), (-1, -1), "RIGHT"),
        ("PADDING", (0, 0), (-1, -1), 6),
    ]))
    elements.append(table)
    elements.append(Spacer(1, 20))
    elements.append(Paragraph("Thank you for shopping with ShopZy!", styles["Normal"]))
    doc.build(elements)
    buffer.seek(0)

    return send_file(buffer, as_attachment=True, download_name=f"ShopZy_Invoice_{order_id}.pdf", mimetype="application/pdf")


@app.route("/contact", methods=["GET", "POST"])
def contact():
    if request.method == "POST":
        db = get_db()
        cur = db.cursor()
        cur.execute("INSERT INTO contacts (name, email, message) VALUES (%s,%s,%s)",
                    (request.form["name"], request.form["email"], request.form["message"]))
        db.commit(); cur.close(); db.close()
        flash("Thanks! We'll get back to you soon.", "success")
        return redirect(url_for("contact"))
    return render_template("contact.html")


# ---------------------------------------------------------------
# Auth
# ---------------------------------------------------------------
@app.route("/signup", methods=["GET", "POST"])
def signup():
    if request.method == "POST":
        username = request.form["username"].strip()
        email = request.form["email"].strip().lower()
        phone = request.form["phone"].strip()
        password = request.form["password"]

        db = get_db()
        cur = db.cursor()
        cur.execute("SELECT id FROM users WHERE email=%s OR username=%s", (email, username))
        if cur.fetchone():
            flash("An account with this email or username already exists.", "error")
            cur.close(); db.close()
            return redirect(url_for("signup"))

        hashed = generate_password_hash(password)
        cur.execute(
            "INSERT INTO users (username, email, phone, password) VALUES (%s,%s,%s,%s)",
            (username, email, phone, hashed),
        )
        db.commit()
        user_id = cur.lastrowid
        cur.close(); db.close()

        session["user_id"] = user_id
        session["username"] = username
        flash("Account created! Welcome to ShopZy.", "success")
        return redirect(url_for("home"))
    return render_template("signup.html")


@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        mode = request.form.get("mode", "password")
        identifier = request.form["identifier"].strip()

        db = get_db()
        cur = db.cursor(dictionary=True)
        cur.execute("SELECT * FROM users WHERE email=%s OR username=%s OR phone=%s",
                    (identifier, identifier, identifier))
        user = cur.fetchone()

        if mode == "password":
            password = request.form["password"]
            if user and check_password_hash(user["password"], password):
                session["user_id"] = user["id"]
                session["username"] = user["username"]
                session["is_admin"] = bool(user["is_admin"])
                cur.close(); db.close()
                flash("Welcome back!", "success")
                return redirect(url_for("admin_dashboard") if user["is_admin"] else url_for("home"))
            cur.close(); db.close()
            flash("Invalid credentials. Please try again.", "error")
            return redirect(url_for("login"))

        elif mode == "otp_verify":
            otp_code = request.form.get("otp_code", "").strip()
            cur.execute(
                """SELECT * FROM otp_codes WHERE identifier=%s AND purpose='login'
                   AND is_used=FALSE AND expires_at > NOW() ORDER BY id DESC LIMIT 1""",
                (identifier,),
            )
            otp_row = cur.fetchone()
            if not user or not otp_row or otp_row["otp_code"] != otp_code:
                cur.close(); db.close()
                flash("Invalid or expired OTP.", "error")
                return redirect(url_for("login"))

            cur.execute("UPDATE otp_codes SET is_used=TRUE WHERE id=%s", (otp_row["id"],))
            db.commit()
            session["user_id"] = user["id"]
            session["username"] = user["username"]
            session["is_admin"] = bool(user["is_admin"])
            cur.close(); db.close()
            flash("Welcome back!", "success")
            return redirect(url_for("admin_dashboard") if user["is_admin"] else url_for("home"))

    return render_template("login.html")


@app.route("/logout")
def logout():
    session.clear()
    flash("You've been logged out.", "success")
    return redirect(url_for("home"))


@app.route("/forgot-password", methods=["GET", "POST"])
def forgot_password():
    if request.method == "POST":
        identifier = request.form["identifier"].strip()
        otp_code = request.form.get("otp_code", "").strip()
        new_password = request.form["new_password"]

        db = get_db()
        cur = db.cursor(dictionary=True)
        cur.execute(
            """SELECT * FROM otp_codes WHERE identifier=%s AND purpose='reset'
               AND is_used=FALSE AND expires_at > NOW() ORDER BY id DESC LIMIT 1""",
            (identifier,),
        )
        otp_row = cur.fetchone()
        if not otp_row or otp_row["otp_code"] != otp_code:
            cur.close(); db.close()
            flash("Invalid or expired OTP.", "error")
            return redirect(url_for("forgot_password"))

        hashed = generate_password_hash(new_password)
        cur.execute("UPDATE users SET password=%s WHERE email=%s OR phone=%s", (hashed, identifier, identifier))
        cur.execute("UPDATE otp_codes SET is_used=TRUE WHERE id=%s", (otp_row["id"],))
        db.commit(); cur.close(); db.close()
        flash("Password reset successful. Please login.", "success")
        return redirect(url_for("login"))

    return render_template("forgot_password.html")


@app.route("/api/send-otp", methods=["POST"])
def send_otp():
    data = request.get_json()
    identifier = data.get("identifier", "").strip()
    purpose = data.get("purpose", "login")

    otp_code = "".join(random.choices(string.digits, k=6))
    expires_at = datetime.now() + timedelta(minutes=10)

    db = get_db()
    cur = db.cursor()
    cur.execute(
        "INSERT INTO otp_codes (identifier, otp_code, purpose, expires_at) VALUES (%s,%s,%s,%s)",
        (identifier, otp_code, purpose, expires_at),
    )
    db.commit(); cur.close(); db.close()

    if "@" in identifier:
        subject = "Your ShopZy login code" if purpose == "login" else "Reset your ShopZy password"
        body = (
            f"Your OTP is: {otp_code}\n\n"
            f"This code is valid for 10 minutes. If you didn't request this, you can ignore this email."
        )
        sent = send_email(identifier, subject, body)
        message = "OTP sent to your email." if sent else "Couldn't send email — check server logs / mail settings."
    else:
        # No SMS provider configured yet — fall back to server console for phone-based OTP requests.
        print(f"[OTP - no SMS provider configured] {purpose} code for {identifier}: {otp_code}")
        message = "SMS OTP isn't set up yet — please use your email instead, or check server console."

    return jsonify({"message": message})


# ---------------------------------------------------------------
# Cart / Wishlist APIs
# ---------------------------------------------------------------
@app.route("/api/cart")
@login_required
def api_cart():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute(
        """SELECT c.product_id, c.quantity, p.name, p.price, p.image_url
           FROM cart c JOIN products p ON p.id = c.product_id
           WHERE c.user_id=%s""",
        (session["user_id"],),
    )
    items = cur.fetchall()
    cur.close(); db.close()
    subtotal = sum(float(i["price"]) * i["quantity"] for i in items)
    return jsonify({"items": items, "subtotal": f"{subtotal:.0f}"})


@app.route("/api/cart/add", methods=["POST"])
@login_required
def api_cart_add():
    data = request.get_json()
    product_id = data["product_id"]
    quantity = data.get("quantity", 1)
    db = get_db()
    cur = db.cursor()
    cur.execute(
        """INSERT INTO cart (user_id, product_id, quantity) VALUES (%s,%s,%s)
           ON DUPLICATE KEY UPDATE quantity = quantity + VALUES(quantity)""",
        (session["user_id"], product_id, quantity),
    )
    db.commit(); cur.close(); db.close()
    return jsonify({"ok": True})


@app.route("/api/cart/update", methods=["POST"])
@login_required
def api_cart_update():
    data = request.get_json()
    db = get_db()
    cur = db.cursor()
    cur.execute(
        "UPDATE cart SET quantity=%s WHERE user_id=%s AND product_id=%s",
        (data["quantity"], session["user_id"], data["product_id"]),
    )
    db.commit(); cur.close(); db.close()
    return jsonify({"ok": True})


@app.route("/api/cart/remove", methods=["POST"])
@login_required
def api_cart_remove():
    data = request.get_json()
    db = get_db()
    cur = db.cursor()
    cur.execute("DELETE FROM cart WHERE user_id=%s AND product_id=%s", (session["user_id"], data["product_id"]))
    db.commit(); cur.close(); db.close()
    return jsonify({"ok": True})


@app.route("/api/wishlist/toggle", methods=["POST"])
@login_required
def api_wishlist_toggle():
    data = request.get_json()
    product_id = data["product_id"]
    db = get_db()
    cur = db.cursor()
    cur.execute("SELECT id FROM wishlist WHERE user_id=%s AND product_id=%s", (session["user_id"], product_id))
    existing = cur.fetchone()
    if existing:
        cur.execute("DELETE FROM wishlist WHERE id=%s", (existing[0],))
        result = "removed"
    else:
        cur.execute("INSERT INTO wishlist (user_id, product_id) VALUES (%s,%s)", (session["user_id"], product_id))
        result = "added"
    db.commit(); cur.close(); db.close()
    return jsonify({"status": result})


# ---------------------------------------------------------------
# Checkout / Orders
# ---------------------------------------------------------------
@app.route("/checkout", methods=["GET", "POST"])
@login_required
def checkout():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute(
        """SELECT c.product_id, c.quantity, p.name, p.price, p.image_url
           FROM cart c JOIN products p ON p.id = c.product_id
           WHERE c.user_id=%s""",
        (session["user_id"],),
    )
    items = cur.fetchall()

    if not items:
        cur.close(); db.close()
        flash("Your cart is empty.", "error")
        return redirect(url_for("products"))

    subtotal = sum(float(i["price"]) * i["quantity"] for i in items)

    if request.method == "POST":
        name = request.form["name"].strip()
        address = request.form["address"].strip()
        payment_mode = request.form["payment_mode"]
        coupon_code = request.form.get("coupon_code", "").strip().upper()

        discount = 0
        if coupon_code:
            cur.execute("SELECT discount_percent FROM coupons WHERE code=%s AND is_active=TRUE", (coupon_code,))
            coupon = cur.fetchone()
            if coupon:
                discount = subtotal * coupon["discount_percent"] / 100

        delivery_charge = 0 if subtotal >= 999 else 49
        total = subtotal - discount + delivery_charge

        estimated_delivery = (datetime.now() + timedelta(days=5)).date()

        cur2 = db.cursor()
        cur2.execute(
            """INSERT INTO orders (user_id, name, address, payment_mode, subtotal, discount, delivery_charge, total_amount, estimated_delivery)
               VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
            (session["user_id"], name, address, payment_mode, subtotal, discount, delivery_charge, total, estimated_delivery),
        )
        order_id = cur2.lastrowid
        for item in items:
            cur2.execute(
                "INSERT INTO order_items (order_id, product_id, quantity, price) VALUES (%s,%s,%s,%s)",
                (order_id, item["product_id"], item["quantity"], item["price"]),
            )
        cur2.execute("INSERT INTO order_tracking (order_id, status) VALUES (%s, 'Placed')", (order_id,))
        cur2.execute("DELETE FROM cart WHERE user_id=%s", (session["user_id"],))
        db.commit()
        cur.close(); cur2.close(); db.close()

        flash(f"Order #{order_id} placed successfully! Estimated delivery: {estimated_delivery.strftime('%d %b %Y')}. Pay via {payment_mode} on delivery/confirmation.", "success")
        return redirect(url_for("order_history"))

    cur.close(); db.close()
    delivery_charge = 0 if subtotal >= 999 else 49
    return render_template("checkout.html", items=items, subtotal=subtotal, delivery_charge=delivery_charge)


@app.route("/api/apply-coupon", methods=["POST"])
@login_required
def api_apply_coupon():
    data = request.get_json()
    code = data.get("code", "").strip().upper()
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT discount_percent FROM coupons WHERE code=%s AND is_active=TRUE", (code,))
    coupon = cur.fetchone()
    cur.close(); db.close()
    if coupon:
        return jsonify({"valid": True, "discount_percent": coupon["discount_percent"]})
    return jsonify({"valid": False, "message": "Invalid or expired coupon code."})


# ---------------------------------------------------------------
# Vendor Portal
# ---------------------------------------------------------------
@app.route("/vendor/signup", methods=["GET", "POST"])
def vendor_signup():
    if request.method == "POST":
        business_name = request.form["business_name"].strip()
        email = request.form["email"].strip().lower()
        phone = request.form.get("phone", "").strip()
        password = request.form["password"]

        db = get_db()
        cur = db.cursor()
        cur.execute("SELECT id FROM vendors WHERE email=%s", (email,))
        if cur.fetchone():
            flash("A vendor account with this email already exists.", "error")
            cur.close(); db.close()
            return redirect(url_for("vendor_signup"))

        hashed = generate_password_hash(password)
        cur.execute(
            "INSERT INTO vendors (business_name, email, phone, password) VALUES (%s,%s,%s,%s)",
            (business_name, email, phone, hashed),
        )
        db.commit(); cur.close(); db.close()
        flash("Vendor account created! An admin needs to approve it before you can log in.", "success")
        return redirect(url_for("vendor_login"))
    return render_template("vendor/signup.html")


@app.route("/vendor/login", methods=["GET", "POST"])
def vendor_login():
    if request.method == "POST":
        email = request.form["email"].strip().lower()
        password = request.form["password"]
        db = get_db()
        cur = db.cursor(dictionary=True)
        cur.execute("SELECT * FROM vendors WHERE email=%s", (email,))
        vendor = cur.fetchone()
        cur.close(); db.close()
        if not vendor or not check_password_hash(vendor["password"], password):
            flash("Invalid vendor credentials.", "error")
            return redirect(url_for("vendor_login"))
        if not vendor["is_approved"]:
            flash("Your vendor account is still pending admin approval.", "error")
            return redirect(url_for("vendor_login"))
        session["vendor_id"] = vendor["id"]
        session["vendor_name"] = vendor["business_name"]
        session["vendor_approved"] = True
        flash(f"Welcome back, {vendor['business_name']}!", "success")
        return redirect(url_for("vendor_dashboard"))
    return render_template("vendor/login.html")


@app.route("/vendor/logout")
def vendor_logout():
    session.pop("vendor_id", None)
    session.pop("vendor_name", None)
    session.pop("vendor_approved", None)
    flash("Vendor logged out.", "success")
    return redirect(url_for("vendor_login"))


@app.route("/vendor/dashboard")
@vendor_required
def vendor_dashboard():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM products WHERE vendor_id=%s ORDER BY created_at DESC", (session["vendor_id"],))
    my_products = cur.fetchall()
    cur.execute(
        """SELECT COUNT(*) AS c, COALESCE(SUM(oi.quantity),0) AS units,
                  COALESCE(SUM(oi.quantity * oi.price),0) AS revenue
           FROM order_items oi JOIN products p ON p.id = oi.product_id
           WHERE p.vendor_id=%s""",
        (session["vendor_id"],),
    )
    stats = cur.fetchone()
    cur.close(); db.close()
    return render_template("vendor/dashboard.html", products=my_products, stats=stats)


@app.route("/vendor/orders")
@vendor_required
def vendor_orders():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute(
        """SELECT o.id, o.status, o.order_date, oi.quantity, oi.price, p.name AS product_name
           FROM order_items oi
           JOIN orders o ON o.id = oi.order_id
           JOIN products p ON p.id = oi.product_id
           WHERE p.vendor_id=%s ORDER BY o.order_date DESC""",
        (session["vendor_id"],),
    )
    rows = cur.fetchall()
    cur.close(); db.close()
    return render_template("vendor/orders.html", rows=rows)


@app.route("/vendor/products/add", methods=["GET", "POST"])
@vendor_required
def vendor_add_product():
    if request.method == "POST":
        db = get_db()
        cur = db.cursor()
        cur.execute(
            """INSERT INTO products (name, description, price, mrp, category, image_url, stock, vendor_id)
               VALUES (%s,%s,%s,%s,%s,%s,%s,%s)""",
            (request.form["name"], request.form["description"], request.form["price"],
             request.form.get("mrp") or None, request.form["category"], request.form["image_url"],
             request.form["stock"], session["vendor_id"]),
        )
        db.commit(); cur.close(); db.close()
        flash("Product added.", "success")
        return redirect(url_for("vendor_dashboard"))
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT name FROM categories")
    categories = [r["name"] for r in cur.fetchall()]
    cur.close(); db.close()
    return render_template("vendor/product_form.html", product=None, categories=categories)


@app.route("/vendor/products/edit/<int:product_id>", methods=["GET", "POST"])
@vendor_required
def vendor_edit_product(product_id):
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM products WHERE id=%s AND vendor_id=%s", (product_id, session["vendor_id"]))
    product = cur.fetchone()
    if not product:
        cur.close(); db.close()
        flash("Product not found.", "error")
        return redirect(url_for("vendor_dashboard"))
    if request.method == "POST":
        cur.execute(
            """UPDATE products SET name=%s, description=%s, price=%s, mrp=%s, category=%s,
               image_url=%s, stock=%s WHERE id=%s AND vendor_id=%s""",
            (request.form["name"], request.form["description"], request.form["price"],
             request.form.get("mrp") or None, request.form["category"], request.form["image_url"],
             request.form["stock"], product_id, session["vendor_id"]),
        )
        db.commit(); cur.close(); db.close()
        flash("Product updated.", "success")
        return redirect(url_for("vendor_dashboard"))
    cur.execute("SELECT name FROM categories")
    categories = [r["name"] for r in cur.fetchall()]
    cur.close(); db.close()
    return render_template("vendor/product_form.html", product=product, categories=categories)


@app.route("/vendor/products/delete/<int:product_id>", methods=["POST"])
@vendor_required
def vendor_delete_product(product_id):
    db = get_db()
    cur = db.cursor()
    cur.execute("DELETE FROM products WHERE id=%s AND vendor_id=%s", (product_id, session["vendor_id"]))
    db.commit(); cur.close(); db.close()
    flash("Product deleted.", "success")
    return redirect(url_for("vendor_dashboard"))


# ---------------------------------------------------------------
# Admin panel
# ---------------------------------------------------------------
@app.route("/admin")
@admin_required
def admin_dashboard():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT COUNT(*) AS c FROM products")
    product_count = cur.fetchone()["c"]
    cur.execute("SELECT COUNT(*) AS c FROM orders")
    order_count = cur.fetchone()["c"]
    cur.execute("SELECT COUNT(*) AS c FROM users")
    user_count = cur.fetchone()["c"]
    cur.execute("SELECT COALESCE(SUM(total_amount),0) AS s FROM orders")
    revenue = cur.fetchone()["s"]

    # Revenue for the last 7 days (fills in zero for days with no orders)
    cur.execute(
        """SELECT DATE(order_date) AS d, SUM(total_amount) AS total
           FROM orders WHERE order_date >= NOW() - INTERVAL 7 DAY
           GROUP BY DATE(order_date) ORDER BY d"""
    )
    revenue_rows = {str(r["d"]): float(r["total"]) for r in cur.fetchall()}
    chart_labels, chart_values = [], []
    for i in range(6, -1, -1):
        day = (datetime.now() - timedelta(days=i)).date()
        chart_labels.append(day.strftime("%d %b"))
        chart_values.append(revenue_rows.get(str(day), 0))

    # Top 5 best-selling products by units sold
    cur.execute(
        """SELECT p.name, SUM(oi.quantity) AS units FROM order_items oi
           JOIN products p ON p.id = oi.product_id
           GROUP BY p.id ORDER BY units DESC LIMIT 5"""
    )
    top_products = cur.fetchall()
    top_labels = [r["name"] for r in top_products]
    top_values = [int(r["units"]) for r in top_products]

    cur.close(); db.close()
    return render_template("admin/dashboard.html", product_count=product_count, order_count=order_count,
                            user_count=user_count, revenue=revenue,
                            chart_labels=chart_labels, chart_values=chart_values,
                            top_labels=top_labels, top_values=top_values)


@app.route("/admin/products")
@admin_required
def admin_products():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM products ORDER BY created_at DESC")
    products_list = cur.fetchall()
    cur.close(); db.close()
    return render_template("admin/products.html", products=products_list)


@app.route("/admin/products/add", methods=["GET", "POST"])
@admin_required
def admin_add_product():
    if request.method == "POST":
        db = get_db()
        cur = db.cursor()
        cur.execute(
            """INSERT INTO products (name, description, price, mrp, category, image_url, stock)
               VALUES (%s,%s,%s,%s,%s,%s,%s)""",
            (request.form["name"], request.form["description"], request.form["price"],
             request.form.get("mrp") or None, request.form["category"], request.form["image_url"],
             request.form["stock"]),
        )
        db.commit(); cur.close(); db.close()
        flash("Product added.", "success")
        return redirect(url_for("admin_products"))
    return render_template("admin/product_form.html", product=None)


@app.route("/admin/products/edit/<int:product_id>", methods=["GET", "POST"])
@admin_required
def admin_edit_product(product_id):
    db = get_db()
    cur = db.cursor(dictionary=True)
    if request.method == "POST":
        cur.execute(
            """UPDATE products SET name=%s, description=%s, price=%s, mrp=%s, category=%s,
               image_url=%s, stock=%s WHERE id=%s""",
            (request.form["name"], request.form["description"], request.form["price"],
             request.form.get("mrp") or None, request.form["category"], request.form["image_url"],
             request.form["stock"], product_id),
        )
        db.commit(); cur.close(); db.close()
        flash("Product updated.", "success")
        return redirect(url_for("admin_products"))
    cur.execute("SELECT * FROM products WHERE id=%s", (product_id,))
    product = cur.fetchone()
    cur.close(); db.close()
    return render_template("admin/product_form.html", product=product)


@app.route("/admin/products/delete/<int:product_id>", methods=["POST"])
@admin_required
def admin_delete_product(product_id):
    db = get_db()
    cur = db.cursor()
    cur.execute("DELETE FROM products WHERE id=%s", (product_id,))
    db.commit(); cur.close(); db.close()
    flash("Product deleted.", "success")
    return redirect(url_for("admin_products"))


@app.route("/admin/orders")
@admin_required
def admin_orders():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute(
        """SELECT o.*, u.username FROM orders o JOIN users u ON u.id = o.user_id
           ORDER BY o.order_date DESC"""
    )
    orders = cur.fetchall()
    cur.close(); db.close()
    return render_template("admin/orders.html", orders=orders)


@app.route("/admin/orders/update-status/<int:order_id>", methods=["POST"])
@admin_required
def admin_update_order_status(order_id):
    status = request.form["status"]
    db = get_db()
    cur = db.cursor()
    cur.execute("UPDATE orders SET status=%s WHERE id=%s", (status, order_id))
    cur.execute("INSERT INTO order_tracking (order_id, status) VALUES (%s, %s)", (order_id, status))
    db.commit(); cur.close(); db.close()
    flash(f"Order #{order_id} marked as {status}.", "success")
    return redirect(url_for("admin_orders"))


@app.route("/admin/orders/resolve-return/<int:order_id>", methods=["POST"])
@admin_required
def admin_resolve_return(order_id):
    decision = request.form["decision"]  # 'approve' or 'reject'
    new_status = "Returned" if decision == "approve" else "Delivered"
    db = get_db()
    cur = db.cursor()
    cur.execute("UPDATE orders SET status=%s WHERE id=%s", (new_status, order_id))
    cur.execute("INSERT INTO order_tracking (order_id, status) VALUES (%s, %s)", (order_id, new_status))
    db.commit(); cur.close(); db.close()
    flash(f"Return for Order #{order_id} {'approved' if decision == 'approve' else 'rejected'}.", "success")
    return redirect(url_for("admin_orders"))


@app.route("/admin/users")
@admin_required
def admin_users():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT id, username, email, phone, is_admin, created_at FROM users ORDER BY created_at DESC")
    users = cur.fetchall()
    cur.close(); db.close()
    return render_template("admin/users.html", users=users)


@app.route("/admin/vendors")
@admin_required
def admin_vendors():
    db = get_db()
    cur = db.cursor(dictionary=True)
    cur.execute("SELECT * FROM vendors ORDER BY created_at DESC")
    vendors = cur.fetchall()
    cur.close(); db.close()
    return render_template("admin/vendors.html", vendors=vendors)


@app.route("/admin/vendors/approve/<int:vendor_id>", methods=["POST"])
@admin_required
def admin_approve_vendor(vendor_id):
    db = get_db()
    cur = db.cursor()
    cur.execute("UPDATE vendors SET is_approved=TRUE WHERE id=%s", (vendor_id,))
    db.commit(); cur.close(); db.close()
    flash("Vendor approved.", "success")
    return redirect(url_for("admin_vendors"))


@app.route("/admin/vendors/reject/<int:vendor_id>", methods=["POST"])
@admin_required
def admin_reject_vendor(vendor_id):
    db = get_db()
    cur = db.cursor()
    cur.execute("DELETE FROM vendors WHERE id=%s", (vendor_id,))
    db.commit(); cur.close(); db.close()
    flash("Vendor rejected and removed.", "success")
    return redirect(url_for("admin_vendors"))


@app.errorhandler(404)
def page_not_found(e):
    return render_template("404.html"), 404


if __name__ == "__main__":
    app.run(debug=False, host="127.0.0.1", port=5000)
