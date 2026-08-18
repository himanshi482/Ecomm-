-- ============================================================
-- ShopZy Store v2 — Database Schema
-- Run as: sudo mysql -u root -p < db.sql
-- ============================================================

CREATE DATABASE IF NOT EXISTS ecommerce_db
  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE ecommerce_db;

CREATE USER IF NOT EXISTS 'techmspire'@'localhost' IDENTIFIED BY 'ChangeThisPassword123!';
GRANT ALL PRIVILEGES ON ecommerce_db.* TO 'techmspire'@'localhost';
FLUSH PRIVILEGES;

-- ---------------------------------------------------------------
-- Users
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) UNIQUE NOT NULL,
    email VARCHAR(100) UNIQUE NOT NULL,
    phone VARCHAR(15),
    password VARCHAR(255) NOT NULL,          -- werkzeug hash, never plain text
    is_admin BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- One-time passwords for OTP login / password reset
CREATE TABLE IF NOT EXISTS otp_codes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    identifier VARCHAR(100) NOT NULL,        -- email or phone
    otp_code VARCHAR(6) NOT NULL,
    purpose VARCHAR(20) NOT NULL,            -- 'login' or 'reset'
    expires_at TIMESTAMP NOT NULL,
    is_used BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Saved delivery addresses
CREATE TABLE IF NOT EXISTS addresses (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    full_name VARCHAR(100) NOT NULL,
    phone VARCHAR(15) NOT NULL,
    line1 VARCHAR(200) NOT NULL,
    city VARCHAR(100) NOT NULL,
    state VARCHAR(100) NOT NULL,
    pincode VARCHAR(10) NOT NULL,
    is_default BOOLEAN DEFAULT FALSE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

-- ---------------------------------------------------------------
-- Catalog
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS categories (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) UNIQUE NOT NULL,
    slug VARCHAR(100) UNIQUE NOT NULL
);

CREATE TABLE IF NOT EXISTS products (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(150) NOT NULL,
    description TEXT,
    features TEXT,                           -- pipe-separated bullet highlights, e.g. "32hr battery|IPX5 water resistant|Bluetooth 5.3"
    price DECIMAL(10,2) NOT NULL,
    mrp DECIMAL(10,2),                       -- strike-through price for discounts
    category VARCHAR(100),
    image_url VARCHAR(500),
    stock INT DEFAULT 100,
    rating DECIMAL(2,1) DEFAULT 4.0,
    rating_count INT DEFAULT 0,
    is_bestseller BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_category (category)
);

-- Safe to re-run: adds the column if this script is run again on an existing database
ALTER TABLE products ADD COLUMN IF NOT EXISTS features TEXT AFTER description;

CREATE TABLE IF NOT EXISTS reviews (
    id INT AUTO_INCREMENT PRIMARY KEY,
    product_id INT NOT NULL,
    user_id INT NOT NULL,
    rating INT NOT NULL,
    comment TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

-- ---------------------------------------------------------------
-- Cart / Wishlist
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS cart (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    product_id INT NOT NULL,
    quantity INT DEFAULT 1,
    added_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE,
    UNIQUE KEY uniq_cart_user_product (user_id, product_id)
);

CREATE TABLE IF NOT EXISTS wishlist (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    product_id INT NOT NULL,
    added_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE CASCADE,
    UNIQUE KEY uniq_wishlist_user_product (user_id, product_id)
);

-- ---------------------------------------------------------------
-- Orders
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS orders (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    name VARCHAR(100) NOT NULL,
    address TEXT NOT NULL,
    payment_mode VARCHAR(50) NOT NULL,       -- COD, Card, UPI, Net Banking
    subtotal DECIMAL(10,2) NOT NULL,
    discount DECIMAL(10,2) DEFAULT 0,
    delivery_charge DECIMAL(10,2) DEFAULT 0,
    total_amount DECIMAL(10,2) NOT NULL,
    status VARCHAR(30) DEFAULT 'Placed',     -- Placed, Shipped, Delivered, Cancelled, Returned, Return Requested
    estimated_delivery DATE,
    return_reason TEXT,
    return_requested_at TIMESTAMP NULL,
    order_date TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

-- Safe to re-run on an existing database
ALTER TABLE orders ADD COLUMN IF NOT EXISTS estimated_delivery DATE;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS return_reason TEXT;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS return_requested_at TIMESTAMP NULL;

CREATE TABLE IF NOT EXISTS order_items (
    id INT AUTO_INCREMENT PRIMARY KEY,
    order_id INT NOT NULL,
    product_id INT NOT NULL,
    quantity INT NOT NULL,
    price DECIMAL(10,2) NOT NULL,
    FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE,
    FOREIGN KEY (product_id) REFERENCES products(id)
);

-- Per-status timeline history, one row per status change, with its own timestamp
CREATE TABLE IF NOT EXISTS order_tracking (
    id INT AUTO_INCREMENT PRIMARY KEY,
    order_id INT NOT NULL,
    status VARCHAR(30) NOT NULL,
    changed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE
);

-- ---------------------------------------------------------------
-- Vendors
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS vendors (
    id INT AUTO_INCREMENT PRIMARY KEY,
    business_name VARCHAR(150) NOT NULL,
    email VARCHAR(100) UNIQUE NOT NULL,
    phone VARCHAR(15),
    password VARCHAR(255) NOT NULL,
    is_approved BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE products ADD COLUMN IF NOT EXISTS vendor_id INT NULL;
ALTER TABLE products ADD COLUMN IF NOT EXISTS view_count INT DEFAULT 0;

CREATE TABLE IF NOT EXISTS coupons (
    id INT AUTO_INCREMENT PRIMARY KEY,
    code VARCHAR(30) UNIQUE NOT NULL,
    discount_percent INT NOT NULL,
    is_active BOOLEAN DEFAULT TRUE
);

-- ---------------------------------------------------------------
-- Contact
-- ---------------------------------------------------------------
CREATE TABLE IF NOT EXISTS contacts (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    email VARCHAR(100) NOT NULL,
    message TEXT NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ---------------------------------------------------------------
-- Sample data
-- ---------------------------------------------------------------
INSERT INTO categories (name, slug) VALUES
('Audio', 'audio'), ('Electronics', 'electronics'), ('Accessories', 'accessories'),
('Laptops', 'laptops'), ('Furniture', 'furniture'), ('Fashion', 'fashion'), ('Home', 'home'),
('Mobiles', 'mobiles'), ('Cameras', 'cameras'), ('Gaming', 'gaming'), ('Wearables', 'wearables'),
('Kitchen Appliances', 'kitchen-appliances'), ('Sports & Fitness', 'sports-fitness'),
('Books & Stationery', 'books-stationery'), ('Toys & Baby Care', 'toys-baby-care')
ON DUPLICATE KEY UPDATE name=name;

INSERT INTO coupons (code, discount_percent) VALUES
('WELCOME10', 10), ('TECH20', 20)
ON DUPLICATE KEY UPDATE code=code;

INSERT INTO products (name, description, features, price, mrp, category, image_url, stock, rating, rating_count, is_bestseller) VALUES
('Boat Rockerz Earbuds', 'True wireless earbuds with 32 hours total playback and ENx noise cancellation.', '32 hours total playback|ENx environmental noise cancellation|IPX4 water resistant|Bluetooth 5.3|Fast charging: 10 min = 3 hours', 1999.00, 2499.00, 'Audio', '/static/images/earbuds.jpg', 120, 4.3, 812, TRUE),
('Samsung Bluetooth Speaker', 'Portable speaker with deep bass and 12-hour battery life.', '12 hour battery life|Deep bass dual driver|IPX7 waterproof|Bluetooth 5.0|Built-in mic for calls', 2569.00, 3199.00, 'Audio', '/static/images/speaker.jpg', 80, 4.1, 340, FALSE),
('External HDD 1TB', 'Slim portable hard drive, USB 3.0, plug and play.', '1TB storage capacity|USB 3.0, backward compatible|Slim 11mm design|Plug and play, no drivers needed|Shock-resistant casing', 5100.00, 5999.00, 'Accessories', '/static/images/hdd.jpg', 60, 4.5, 210, FALSE),
('Fitness Band', 'Heart-rate and SpO2 tracking band with 7-day battery.', '24x7 heart rate monitoring|SpO2 blood oxygen tracking|7-day battery life|5ATM water resistant|Sleep tracking', 3100.00, 3699.00, 'Accessories', '/static/images/fitness-band.jpg', 100, 4.0, 156, FALSE),
('Gaming Monitor 24"', '75Hz Full HD monitor with slim bezels, ideal for gaming and work.', '24-inch Full HD 1920x1080|75Hz refresh rate|Slim bezel design|HDMI + VGA ports|Low blue light mode', 11450.00, 13999.00, 'Electronics', '/static/images/monitor.jpg', 40, 4.4, 98, TRUE),
('Laptop 14-inch', 'Lightweight laptop, 8GB RAM, 512GB SSD, all-day battery.', '8GB RAM, 512GB SSD|14-inch Full HD display|Up to 10 hours battery life|Backlit keyboard|1.4kg lightweight body', 43999.00, 49999.00, 'Laptops', '/static/images/laptop.jpg', 25, 4.6, 430, TRUE),
('HP Laser Printer', 'Compact monochrome laser printer for home and office.', '20 pages per minute|Compact design|USB connectivity|Low toner cost per page|Auto power-save mode', 8759.00, 9999.00, 'Electronics', '/static/images/printer.jpg', 30, 4.2, 76, FALSE),
('Mechanical Keyboard', 'RGB backlit mechanical keyboard with blue switches.', 'Blue clicky switches|Per-key RGB backlight|Anti-ghosting N-key rollover|Durable aluminium frame|Detachable USB-C cable', 1300.00, 1799.00, 'Accessories', '/static/images/keyboard.jpg', 150, 4.3, 289, FALSE),
('Soundbar 2.1', 'Home theatre soundbar with wireless subwoofer.', '2.1 channel, wireless subwoofer|120W peak output|Bluetooth + HDMI ARC + Optical|Multiple EQ modes|Remote control included', 9999.00, 11999.00, 'Audio', '/static/images/soundbar.jpg', 35, 4.1, 64, FALSE),
('USB-C Cable 1m', 'Fast charging USB-C cable, braided, 1 metre.', '60W fast charging support|Braided, tangle-free design|1 metre length|480Mbps data transfer|10,000+ bend lifespan', 399.00, 599.00, 'Accessories', '/static/images/cable.jpg', 300, 4.0, 512, FALSE),
('Samsung Webcam HD', '1080p webcam with built-in mic, ideal for calls.', '1080p Full HD video|Built-in noise-reducing mic|Auto light correction|Universal clip mount|Plug and play USB', 4599.00, 5299.00, 'Electronics', '/static/images/webcam.jpg', 55, 4.2, 88, FALSE),
('Wireless Mouse', 'Ergonomic wireless mouse with silent clicks.', 'Silent click buttons|2.4GHz wireless, 10m range|Ergonomic contoured shape|Up to 12 months battery life|Adjustable DPI', 799.00, 999.00, 'Accessories', '/static/images/mouse.jpg', 200, 4.3, 645, FALSE),
('Smartphone X1', '6.5" AMOLED display, 128GB storage, triple camera.', '6.5" AMOLED 90Hz display|128GB storage, 8GB RAM|Triple rear camera, 50MP main|5000mAh battery, 33W fast charging|In-display fingerprint sensor', 23999.00, 27999.00, 'Electronics', '/static/images/phone.jpg', 45, 4.4, 501, TRUE),
('Smart TV 43"', '43-inch 4K Smart TV with built-in streaming apps.', '43-inch 4K Ultra HD|Built-in streaming apps|Dolby Audio support|3x HDMI, 2x USB ports|Voice remote included', 27999.00, 32999.00, 'Electronics', '/static/images/tv.jpg', 20, 4.5, 133, FALSE),
('Router Dual Band', 'AC1200 dual-band Wi-Fi router with 4 antennas.', 'AC1200 dual-band speed|4 high-gain antennas|Parental controls|Guest network support|Easy app-based setup', 3726.00, 4299.00, 'Electronics', '/static/images/router.jpg', 70, 4.0, 92, FALSE),
('Power Bank 20,000mAh', 'High-capacity power bank with fast charging support.', '20,000mAh capacity|22.5W fast charging|3 output ports|LED charge indicator|Multi-device protection', 1999.00, 2499.00, 'Accessories', '/static/images/powerbank.jpg', 180, 4.2, 378, FALSE),
('Smartwatch Pro', 'AMOLED smartwatch with fitness tracking and calling.', '1.43" AMOLED display|Bluetooth calling|100+ sports modes|7-day battery life|SpO2 and heart rate tracking', 5499.00, 6999.00, 'Accessories', '/static/images/smartwatch.jpg', 90, 4.3, 265, TRUE),
('Office Chair', 'Ergonomic mesh-back office chair with lumbar support.', 'Breathable mesh back|Adjustable lumbar support|Height-adjustable armrests|360° swivel with smooth wheels|Weight capacity 120kg', 6999.00, 8499.00, 'Furniture', '/static/images/chair.jpg', 40, 4.1, 54, FALSE),
('Backpack 30L', 'Water-resistant laptop backpack with padded compartment.', '30L capacity|Fits up to 15.6" laptop|Water-resistant fabric|Padded back and straps|Multiple organiser compartments', 1499.00, 1899.00, 'Fashion', '/static/images/backpack.jpg', 130, 4.4, 198, FALSE),
('Coffee Maker', 'Automatic drip coffee maker, 0.6L capacity.', '0.6L brewing capacity|Auto shut-off safety|Reusable filter, no paper needed|Anti-drip system|Compact countertop design', 2299.00, 2799.00, 'Home', '/static/images/coffeemaker.jpg', 65, 4.0, 41, FALSE)
ON DUPLICATE KEY UPDATE features = VALUES(features);

INSERT INTO products (name, description, features, price, mrp, category, image_url, stock, rating, rating_count, is_bestseller) VALUES
('Galaxy Nova 5G', '6.7" AMOLED flagship with 5G and 108MP camera.', '6.7" AMOLED 120Hz display|108MP quad camera|5G dual SIM|5000mAh, 65W fast charging|8GB RAM, 256GB storage', 34999.00, 39999.00, 'Mobiles', '/static/images/mobile1.jpg', 40, 4.5, 620, TRUE),
('Pixel Lite 4G', 'Clean-Android budget phone with great daylight camera.', '6.1" FHD+ display|50MP main camera|4GB RAM, 128GB storage|4500mAh battery|Stock Android, fast updates', 15999.00, 18999.00, 'Mobiles', '/static/images/mobile2.jpg', 60, 4.2, 310, FALSE),
('Fold Flex 5G', 'Foldable smartphone with dual-screen multitasking.', 'Foldable 7.6" inner display|Triple 50MP camera system|12GB RAM, 512GB storage|4400mAh dual battery|S-Pen support', 89999.00, 99999.00, 'Mobiles', '/static/images/mobile3.jpg', 10, 4.6, 88, FALSE),
('Value Phone C2', 'Reliable everyday 4G phone with large battery.', '6.5" HD+ display|5000mAh long-life battery|13MP dual camera|4GB RAM, 64GB storage|Face unlock', 8499.00, 9999.00, 'Mobiles', '/static/images/mobile4.jpg', 90, 4.0, 245, FALSE),

('Mirrorless Pro X', '24MP mirrorless camera with interchangeable lens.', '24MP APS-C sensor|4K video recording|Interchangeable lens mount|5-axis image stabilisation|Flip touchscreen', 54999.00, 62999.00, 'Cameras', '/static/images/camera1.jpg', 15, 4.6, 74, TRUE),
('Action Cam 4K', 'Waterproof action camera for sports and travel.', '4K60fps recording|Waterproof up to 10m|Built-in image stabilisation|Wi-Fi + app control|170° wide-angle lens', 7999.00, 9499.00, 'Cameras', '/static/images/camera2.jpg', 45, 4.3, 190, FALSE),
('DSLR Starter 1200D', 'Beginner-friendly DSLR with kit lens.', '18MP CMOS sensor|18-55mm kit lens included|Full HD video|Wi-Fi image transfer|Beginner guide mode', 32999.00, 37999.00, 'Cameras', '/static/images/camera3.jpg', 20, 4.4, 133, FALSE),
('Security Cam WiFi', '1080p indoor Wi-Fi camera with night vision.', '1080p Full HD|Night vision up to 10m|Two-way audio|Motion alerts on app|Cloud + SD card storage', 1899.00, 2399.00, 'Cameras', '/static/images/camera4.jpg', 100, 4.1, 356, FALSE),

('Console X Series', 'Next-gen gaming console with 1TB SSD.', '1TB SSD storage|4K 120fps gaming|Ray tracing support|Backward compatible|Wireless controller included', 44999.00, 49999.00, 'Gaming', '/static/images/gaming1.jpg', 25, 4.7, 410, TRUE),
('Gaming Controller Pro', 'Wireless controller with programmable back buttons.', 'Wireless, 40hr battery|Programmable back paddles|Hair-trigger locks|Vibration feedback|Multi-platform support', 4499.00, 5299.00, 'Gaming', '/static/images/gaming2.jpg', 70, 4.3, 267, FALSE),
('RGB Gaming Chair', 'Racing-style gaming chair with lumbar cushion.', 'Racing-style ergonomic design|Adjustable armrests and recline|Lumbar + neck cushion included|Metal frame, 150kg capacity|360° swivel wheels', 12999.00, 15999.00, 'Gaming', '/static/images/gaming3.jpg', 18, 4.2, 96, FALSE),
('Gaming Headset 7.1', 'Surround sound headset with noise-cancelling mic.', '7.1 surround sound|Noise-cancelling boom mic|RGB lighting|Memory foam ear cushions|Multi-platform 3.5mm + USB', 2999.00, 3799.00, 'Gaming', '/static/images/gaming4.jpg', 85, 4.3, 302, FALSE),

('SmartWatch Series 5', 'AMOLED smartwatch with GPS and ECG.', '1.9" AMOLED always-on display|Built-in GPS|ECG + SpO2 sensor|10-day battery life|100+ workout modes', 8999.00, 10999.00, 'Wearables', '/static/images/wearable1.jpg', 55, 4.5, 289, TRUE),
('Fitness Ring', 'Sleep and activity tracking smart ring.', 'Titanium body|Sleep stage tracking|Heart rate + SpO2|7-day battery life|Water resistant 100m', 12999.00, 14999.00, 'Wearables', '/static/images/wearable2.jpg', 30, 4.1, 58, FALSE),
('Kids Smartwatch', 'GPS tracking watch for kids with calling.', 'Live GPS location tracking|2-way calling|SOS emergency button|Camera + games|School mode', 3499.00, 4299.00, 'Wearables', '/static/images/wearable3.jpg', 65, 4.0, 121, FALSE),
('Smart Glasses Audio', 'Audio smart glasses with open-ear speakers.', 'Open-ear audio speakers|UV400 lens protection|Touch controls|5-hour playback|IPX4 splash resistant', 6999.00, 8499.00, 'Wearables', '/static/images/wearable4.jpg', 40, 4.0, 47, FALSE),

('Air Fryer 5L', 'Digital air fryer with 8 preset cooking modes.', '5L large capacity|8 digital preset modes|Rapid air circulation|Non-stick removable basket|Auto shut-off timer', 4999.00, 5999.00, 'Kitchen Appliances', '/static/images/kitchen1.jpg', 60, 4.4, 388, TRUE),
('Mixer Grinder 750W', '750W mixer grinder with 3 stainless steel jars.', '750W powerful motor|3 stainless steel jars|Overload protection|5-year motor warranty|Ergonomic non-slip base', 2799.00, 3299.00, 'Kitchen Appliances', '/static/images/kitchen2.jpg', 80, 4.2, 214, FALSE),
('Microwave Oven 20L', 'Solo microwave oven with 5 power levels.', '20L capacity|5 power levels|Defrost function|Child safety lock|Easy-clean cavity', 6499.00, 7499.00, 'Kitchen Appliances', '/static/images/kitchen3.jpg', 35, 4.1, 102, FALSE),
('Induction Cooktop', 'Slim induction cooktop with touch panel.', 'Touch control panel|8 preset cooking modes|Auto voltage regulation|Overheat protection|Compact slim design', 2299.00, 2799.00, 'Kitchen Appliances', '/static/images/kitchen4.jpg', 70, 4.0, 165, FALSE),

('Treadmill Fold-Pro', 'Foldable motorised treadmill for home use.', 'Foldable space-saving design|12 preset workout programs|Max speed 14km/h|LCD display with heart rate|Shock-absorbing deck', 27999.00, 32999.00, 'Sports & Fitness', '/static/images/sports1.jpg', 12, 4.3, 68, FALSE),
('Yoga Mat Pro', 'Non-slip extra-thick yoga and exercise mat.', '6mm extra-thick cushioning|Non-slip textured surface|Eco-friendly TPE material|Carry strap included|183x61cm size', 999.00, 1299.00, 'Sports & Fitness', '/static/images/sports2.jpg', 200, 4.4, 512, TRUE),
('Adjustable Dumbbells', 'Space-saving adjustable dumbbell pair, 5-25kg each.', 'Adjustable 5-25kg per dumbbell|Quick-lock weight change|Space-saving vs full rack|Non-slip grip handle|Includes storage tray', 8999.00, 10999.00, 'Sports & Fitness', '/static/images/sports3.jpg', 25, 4.5, 143, FALSE),
('Cricket Kit Full Size', 'Full-size cricket kit with bat, pads and gloves.', 'Full-size kashmir willow bat|Batting pads + gloves included|Padded kit bag|Suitable for tennis + leather ball|Ideal for club-level play', 3999.00, 4799.00, 'Sports & Fitness', '/static/images/sports4.jpg', 30, 4.2, 76, FALSE),

('Bestseller Novel Pack', 'Set of 5 bestselling fiction novels.', '5-book bestseller bundle|Mixed genre fiction|Paperback, premium print|Great for gifting|Free bookmark included', 1499.00, 1999.00, 'Books & Stationery', '/static/images/books1.jpg', 100, 4.6, 234, TRUE),
('Premium Notebook Set', 'Set of 3 hardcover ruled notebooks, 200 pages each.', '3-notebook set|200 ruled pages each|Hardcover, elastic closure|Ribbon bookmark|A5 size, ideal for journaling', 699.00, 899.00, 'Books & Stationery', '/static/images/books2.jpg', 150, 4.3, 178, FALSE),
('Fountain Pen Set', 'Premium fountain pen with ink cartridges.', 'Smooth iridium nib|Comes with 6 ink cartridges|Metal body, brushed finish|Gift box packaging|Refillable converter included', 1299.00, 1599.00, 'Books & Stationery', '/static/images/books3.jpg', 60, 4.4, 92, FALSE),
('Kids Learning Flashcards', '200-card flashcard set for early learning.', '200 cards, 10 topics|Alphabets, numbers, shapes, animals|Durable laminated cards|Ages 2-6|Compact storage box', 599.00, 799.00, 'Books & Stationery', '/static/images/books4.jpg', 120, 4.2, 145, FALSE),

('Baby Stroller Deluxe', 'Foldable baby stroller with reclining seat.', 'One-hand fold mechanism|Reclining seat, 4 positions|Large under-seat storage|All-terrain wheels|5-point safety harness', 8999.00, 10999.00, 'Toys & Baby Care', '/static/images/toys1.jpg', 20, 4.5, 87, TRUE),
('Building Blocks 200pc', 'Creative building block set for kids 3+.', '200 colourful pieces|Compatible with major brick brands|Storage box included|Boosts creativity + motor skills|Ages 3 and up', 1299.00, 1599.00, 'Toys & Baby Care', '/static/images/toys2.jpg', 90, 4.4, 320, FALSE),
('Baby Monitor Cam', 'Wireless video baby monitor with night vision.', 'Wireless 720p video feed|Night vision + lullabies|Two-way talk|Temperature monitor|Long-range up to 300m', 3499.00, 4299.00, 'Toys & Baby Care', '/static/images/toys3.jpg', 35, 4.3, 111, FALSE),
('RC Stunt Car', 'Remote control stunt car with 360° spin.', '360° spin stunts|Rechargeable battery, 20min play|2.4GHz remote, no interference|LED lights|Ages 6 and up', 1799.00, 2299.00, 'Toys & Baby Care', '/static/images/toys4.jpg', 75, 4.1, 168, FALSE)
ON DUPLICATE KEY UPDATE features = VALUES(features);
