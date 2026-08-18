// ============================================================
// ShopZy — Frontend interactions
// ============================================================

function toggleCart() {
  const drawer = document.getElementById('cartDrawer');
  const overlay = document.getElementById('cartOverlay');
  const opening = !drawer.classList.contains('open');
  drawer.classList.toggle('open');
  overlay.classList.toggle('open');
  if (opening) loadCartDrawer();
}

function loadCartDrawer() {
  const body = document.getElementById('cartDrawerBody');
  body.innerHTML = `
    <div class="skeleton-row"><div class="skeleton skeleton-thumb"></div><div class="skeleton-lines"><div class="skeleton skeleton-line"></div><div class="skeleton skeleton-line short"></div></div></div>
    <div class="skeleton-row"><div class="skeleton skeleton-thumb"></div><div class="skeleton-lines"><div class="skeleton skeleton-line"></div><div class="skeleton skeleton-line short"></div></div></div>
  `;
  fetch('/api/cart').then(r => r.json()).then(data => {
    if (!data.items || data.items.length === 0) {
      body.innerHTML = '<p style="color:var(--slate);font-size:0.9rem;">Your cart is empty.</p>';
      return;
    }
    body.innerHTML = data.items.map(item => `
      <div style="display:flex;gap:12px;margin-bottom:16px;">
        <img src="${item.image_url}" style="width:56px;height:56px;object-fit:cover;border-radius:8px;" onerror="this.src='https://via.placeholder.com/56'">
        <div style="flex:1;">
          <div style="font-size:0.85rem;font-weight:600;">${item.name}</div>
          <div style="font-family:var(--font-mono);font-size:0.85rem;">₹${item.price} × ${item.quantity}</div>
        </div>
        <button onclick="removeFromCart(${item.product_id})" style="background:none;color:var(--red);">✕</button>
      </div>
    `).join('') + `<div style="border-top:1px solid var(--border);padding-top:12px;margin-top:12px;font-weight:700;">Subtotal: ₹${data.subtotal}</div>`;
  });
}

function loadFullCart() {
  fetch('/api/cart').then(r => r.json()).then(data => {
    const el = document.getElementById('cartPageContent');
    if (!el) return;
    if (!data.items || data.items.length === 0) {
      el.innerHTML = '<p style="color:var(--slate);">Your cart is empty. <a href="/products" style="color:var(--indigo);">Browse products →</a></p>';
      return;
    }
    el.innerHTML = data.items.map(item => `
      <div style="display:flex;gap:16px;align-items:center;background:var(--white);border:1px solid var(--border);border-radius:var(--radius);padding:16px;margin-bottom:12px;">
        <img src="${item.image_url}" style="width:72px;height:72px;object-fit:cover;border-radius:8px;" onerror="this.src='https://via.placeholder.com/72'">
        <div style="flex:1;">
          <div style="font-weight:600;">${item.name}</div>
          <div style="font-family:var(--font-mono);color:var(--slate);font-size:0.9rem;">₹${item.price} each</div>
        </div>
        <div style="display:flex;align-items:center;gap:8px;">
          <button onclick="updateQty(${item.product_id}, ${item.quantity - 1})" class="btn btn-outline" style="padding:4px 10px;">−</button>
          <span>${item.quantity}</span>
          <button onclick="updateQty(${item.product_id}, ${item.quantity + 1})" class="btn btn-outline" style="padding:4px 10px;">+</button>
        </div>
        <div style="font-family:var(--font-mono);font-weight:700;min-width:80px;text-align:right;">₹${(item.price * item.quantity).toFixed(0)}</div>
        <button onclick="removeFromCart(${item.product_id})" style="background:none;color:var(--red);">Remove</button>
      </div>
    `).join('') + `
      <div style="text-align:right;margin-top:24px;">
        <div style="font-size:1.2rem;font-weight:700;margin-bottom:12px;">Subtotal: ₹${data.subtotal}</div>
        <a href="/checkout" class="btn btn-primary">Proceed to Checkout →</a>
      </div>`;
  });
}

function addToCart(productId) {
  fetch('/api/cart/add', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({product_id: productId, quantity: 1})
  }).then(r => {
    if (r.status === 401) { window.location.href = '/login'; return; }
    return r.json();
  }).then(() => { loadCartDrawer(); toggleCart(); showToast('Added to cart', 'success'); });
}

function updateQty(productId, qty) {
  if (qty < 1) { removeFromCart(productId); return; }
  fetch('/api/cart/update', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({product_id: productId, quantity: qty})
  }).then(() => loadFullCart());
}

function removeFromCart(productId) {
  fetch('/api/cart/remove', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({product_id: productId})
  }).then(() => { loadCartDrawer(); loadFullCart(); showToast('Removed from cart', 'info'); });
}

function toggleWishlist(productId, btnEl) {
  fetch('/api/wishlist/toggle', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({product_id: productId})
  }).then(r => {
    if (r.status === 401) { window.location.href = '/login'; return; }
    return r.json();
  }).then(data => {
    if (!data) return;
    const isAdded = data.status === 'added';
    showToast(isAdded ? 'Added to wishlist ♥' : 'Removed from wishlist', 'success');
    if (btnEl) {
      btnEl.classList.toggle('active', isAdded);
      if (btnEl.classList.contains('wishlist-detail-btn')) {
        btnEl.innerHTML = isAdded ? '♥ In Wishlist' : '♡ Wishlist';
      } else {
        btnEl.innerHTML = isAdded ? '♥' : '♡';
      }
      btnEl.classList.remove('pop');
      void btnEl.offsetWidth; // restart animation
      btnEl.classList.add('pop');
    }
  });
}

// ---------------------------------------------------------------
// Toast notifications
// ---------------------------------------------------------------
function showToast(message, type) {
  type = type || 'info';
  const container = document.getElementById('toastContainer');
  if (!container) { return; }
  const toast = document.createElement('div');
  toast.className = `toast ${type}`;
  toast.textContent = message;
  container.appendChild(toast);
  setTimeout(() => {
    toast.classList.add('fade-out');
    setTimeout(() => toast.remove(), 300);
  }, 2800);
}

// ---------------------------------------------------------------
// Dark mode toggle
// ---------------------------------------------------------------
function toggleTheme() {
  const html = document.documentElement;
  const isDark = html.getAttribute('data-theme') === 'dark';
  if (isDark) {
    html.removeAttribute('data-theme');
    localStorage.setItem('theme', 'light');
  } else {
    html.setAttribute('data-theme', 'dark');
    localStorage.setItem('theme', 'dark');
  }
  updateThemeIcon();
}
const SUN_ICON = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="5"/><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/></svg>';
const MOON_ICON = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>';
function updateThemeIcon() {
  const btn = document.getElementById('themeToggleBtn');
  if (!btn) return;
  btn.innerHTML = document.documentElement.getAttribute('data-theme') === 'dark' ? SUN_ICON : MOON_ICON;
}
document.addEventListener('DOMContentLoaded', updateThemeIcon);

document.addEventListener('DOMContentLoaded', () => {
  document.querySelectorAll('.flash-msg').forEach(el => {
    setTimeout(() => {
      el.classList.add('fade-out');
      setTimeout(() => el.remove(), 400);
    }, 4000);
  });
});

// ---------------------------------------------------------------
// Quick View modal
// ---------------------------------------------------------------
function openQuickView(productId) {
  const overlay = document.getElementById('qvOverlay');
  const body = document.getElementById('qvBody');
  body.innerHTML = '<p style="color:var(--slate);">Loading...</p>';
  overlay.classList.add('open');
  fetch(`/api/product/${productId}`).then(r => r.json()).then(p => {
    body.innerHTML = `
      <img src="${p.image_url}" onerror="this.src='https://via.placeholder.com/220x220?text=ShopZy'">
      <div style="flex:1;min-width:220px;">
        <div style="color:var(--slate);font-size:0.78rem;text-transform:uppercase;">${p.category}</div>
        <h2 style="font-size:1.2rem;margin:6px 0;">${p.name}</h2>
        <div style="font-size:0.85rem;color:var(--slate);margin-bottom:10px;">★ ${p.rating} (${p.rating_count} reviews)</div>
        <div style="font-family:var(--font-mono);font-weight:700;font-size:1.3rem;margin-bottom:10px;">₹${p.price}</div>
        <p style="color:var(--slate);font-size:0.88rem;margin-bottom:16px;">${p.description}</p>
        <div style="display:flex;gap:10px;">
          <button class="btn btn-primary" onclick="addToCart(${p.id}); closeQuickView();">Add to Cart</button>
          <a href="/product/${p.id}" class="btn btn-outline">View Full Details</a>
        </div>
      </div>
    `;
  });
}
function closeQuickView() {
  document.getElementById('qvOverlay').classList.remove('open');
}

// ---------------------------------------------------------------
// Hero slider — smooth auto-rotating carousel with dots + arrows
// ---------------------------------------------------------------
let sliderIndex = 0;
let sliderTimer = null;

function initHeroSlider() {
  const slides = document.querySelectorAll('#heroSlider .slide');
  if (!slides.length) return;
  startSliderTimer();

  const slider = document.getElementById('heroSlider');
  slider.addEventListener('mouseenter', () => clearInterval(sliderTimer));
  slider.addEventListener('mouseleave', startSliderTimer);
}

function startSliderTimer() {
  clearInterval(sliderTimer);
  sliderTimer = setInterval(() => moveSlide(1), 4500);
}

function goToSlide(index) {
  const slides = document.querySelectorAll('#heroSlider .slide');
  const dots = document.querySelectorAll('#sliderDots .dot');
  slides[sliderIndex].classList.remove('active');
  dots[sliderIndex].classList.remove('active');
  sliderIndex = index;
  slides[sliderIndex].classList.add('active');
  dots[sliderIndex].classList.add('active');
  startSliderTimer();
}

function moveSlide(direction) {
  const slides = document.querySelectorAll('#heroSlider .slide');
  const next = (sliderIndex + direction + slides.length) % slides.length;
  goToSlide(next);
}

// ---------------------------------------------------------------
// Scroll reveal — fade product cards in as they enter the viewport
// ---------------------------------------------------------------
function initScrollReveal() {
  const cards = document.querySelectorAll('.reveal-group .product-card');
  if (!cards.length) return;
  const observer = new IntersectionObserver((entries) => {
    entries.forEach((entry, i) => {
      if (entry.isIntersecting) {
        setTimeout(() => entry.target.classList.add('revealed'), i * 60);
        observer.unobserve(entry.target);
      }
    });
  }, { threshold: 0.15 });
  cards.forEach(card => observer.observe(card));
}
