(function () {
  "use strict";

  var TEXT_SIZE_KEY = "promomap_text_size";
  var THEME_KEY = "promoro_theme_v1";
  var BASKET_KEY = "promoro_web_basket_v1";

  function applyTextSize(size) {
    var root = document.documentElement;
    if (size === "large" || size === "xlarge") {
      root.setAttribute("data-text-size", size);
    } else {
      root.removeAttribute("data-text-size");
      size = "normal";
    }
    var buttons = document.querySelectorAll("[data-set-text-size]");
    buttons.forEach(function (btn) {
      btn.setAttribute("aria-pressed", btn.getAttribute("data-set-text-size") === size ? "true" : "false");
    });
    try { localStorage.setItem(TEXT_SIZE_KEY, size); } catch (_) {}
  }

  function setThemeIcon(btn, theme) {
    if (!btn) return;
    var ns = "http://www.w3.org/2000/svg";
    var svg = document.createElementNS(ns, "svg");
    svg.setAttribute("width", "18");
    svg.setAttribute("height", "18");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("fill", "none");
    svg.setAttribute("stroke", "currentColor");
    svg.setAttribute("stroke-width", "1.6");
    svg.setAttribute("stroke-linecap", "round");
    svg.setAttribute("stroke-linejoin", "round");
    svg.setAttribute("aria-hidden", "true");
    if (theme === "dark") {
      var circle = document.createElementNS(ns, "circle");
      circle.setAttribute("cx", "12");
      circle.setAttribute("cy", "12");
      circle.setAttribute("r", "4");
      var rays = document.createElementNS(ns, "path");
      rays.setAttribute("d", "M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41");
      svg.appendChild(circle);
      svg.appendChild(rays);
    } else {
      var moon = document.createElementNS(ns, "path");
      moon.setAttribute("d", "M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z");
      svg.appendChild(moon);
    }
    btn.replaceChildren(svg);
  }

  function applyTheme(theme) {
    var root = document.documentElement;
    var btn = document.getElementById("theme-toggle-btn");
    if (theme === "dark") {
      root.setAttribute("data-theme", "dark");
      setThemeIcon(btn, "dark");
    } else {
      root.removeAttribute("data-theme");
      setThemeIcon(btn, "light");
      theme = "light";
    }
    try { localStorage.setItem(THEME_KEY, theme); } catch (_) {}
  }

  function normalizeRo(str) {
    return String(str || "")
      .toLowerCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "");
  }

  function formatLei(val) {
    return Number(val || 0).toFixed(2).replace(".", ",") + " lei";
  }

  function displayCityName(city) {
    return String(city || "").trim() === "Bucharest" ? "București" : String(city || "");
  }

  function formatFreshnessRo(isoStr) {
    if (!isoStr) return "";
    try {
      var d = new Date(isoStr);
      if (isNaN(d.getTime())) return "";
      return d.toLocaleString("ro-RO", {
        timeZone: "Europe/Bucharest",
        day: "numeric",
        month: "short",
        hour: "2-digit",
        minute: "2-digit"
      });
    } catch (_) {
      return "";
    }
  }

  function computeUnitPrice(title, price) {
    var numPrice = Number(price);
    if (!title || !isFinite(numPrice) || numPrice <= 0) return "";
    var s = String(title).toLowerCase();
    // Skip percentages, dimensions, or ambiguous multi-attribute titles
    var multMatch = s.match(/(\d+)\s*[x×]\s*(\d+(?:[.,]\d+)?)\s*(kg|g|l|ml)\b/);
    var qty = 0;
    var unit = "";
    if (multMatch) {
      var count = parseFloat(multMatch[1]);
      var each = parseFloat(multMatch[2].replace(",", "."));
      unit = multMatch[3];
      qty = count * each;
    } else {
      var m = s.match(/(?:^|[\s(])(\d+(?:[.,]\d+)?)\s*(kg|g|l|ml)\b/);
      if (m) {
        qty = parseFloat(m[1].replace(",", "."));
        unit = m[2];
      } else if (/(?:^|\s)kg\b/.test(s) && !/\b(?:\/\s*kg|100\s*g)\b/.test(s)) {
        qty = 1;
        unit = "kg";
      }
    }
    if (!qty || !unit) return "";
    var baseQty = qty;
    var baseUnit = unit;
    if (unit === "g") {
      baseQty = qty / 1000;
      baseUnit = "kg";
    } else if (unit === "ml") {
      baseQty = qty / 1000;
      baseUnit = "l";
    }
    if (baseQty < 0.05 || baseQty > 50) return "";
    var perUnit = numPrice / baseQty;
    if (!isFinite(perUnit) || perUnit <= 0 || perUnit > 5000) return "";
    return formatLei(perUnit) + "/" + baseUnit;
  }

  function formatOpeningHoursRo(hours) {
    if (!hours || typeof hours !== "object") return "";
    var parts = [];
    if (hours["mon-sat"]) parts.push("L-S " + hours["mon-sat"]);
    if (hours["sun"]) parts.push("D " + hours["sun"]);
    return parts.join(" · ");
  }

  function isDisabledChain(p, disabledSet) {
    if (!disabledSet || !disabledSet.size) return false;
    var cid = p && p.chain_id ? String(p.chain_id).trim().toLowerCase() : "";
    var cname = p && p.chain_name ? String(p.chain_name).trim().toLowerCase() : "";
    return (cid && disabledSet.has(cid)) || (cname && disabledSet.has(cname));
  }

  function fetchDisabledChains() {
    return fetch("/catalog/config.json", { cache: "no-cache" })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (cfg) {
        var s = new Set();
        if (cfg && Array.isArray(cfg.disabled_chain_ids)) {
          cfg.disabled_chain_ids.forEach(function (id) {
            if (id != null && String(id).trim()) s.add(String(id).trim().toLowerCase());
          });
        }
        return s;
      })
      .catch(function () { return new Set(); });
  }

  function chainCssClass(chainName) {
    var low = String(chainName || "").toLowerCase();
    if (low.indexOf("kaufland") !== -1) return "chain-chip chain-kaufland";
    if (low.indexOf("lidl") !== -1) return "chain-chip chain-lidl";
    if (low.indexOf("auchan") !== -1) return "chain-chip chain-auchan";
    if (low.indexOf("carrefour") !== -1) return "chain-chip chain-carrefour";
    if (low.indexOf("penny") !== -1) return "chain-chip chain-penny";
    return "chain-chip";
  }

  var FIRST_PARTY_PRODUCT_IMG_RE = /^(?:https:\/\/promomaps\.web\.app)?\/assets\/products\/[a-z0-9-]+\.webp$/;
  function isAuthorizedFirstPartyImage(url) {
    return typeof url === "string" && FIRST_PARTY_PRODUCT_IMG_RE.test(url.trim());
  }

  // Restore accessibility & theme preferences immediately (defaults: A+ large text & dark mode)
  try {
    applyTextSize(localStorage.getItem(TEXT_SIZE_KEY) || "large");
    var savedTheme = localStorage.getItem(THEME_KEY);
    if (savedTheme === "light" || savedTheme === "dark") {
      applyTheme(savedTheme);
    } else {
      applyTheme("dark");
    }
  } catch (_) {
    applyTextSize("large");
    applyTheme("dark");
  }

  document.addEventListener("DOMContentLoaded", function () {
    // Text size buttons
    document.querySelectorAll("[data-set-text-size]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        applyTextSize(btn.getAttribute("data-set-text-size"));
      });
    });

    // Dark mode toggle
    var themeBtn = document.getElementById("theme-toggle-btn");
    if (themeBtn) {
      var cur = document.documentElement.getAttribute("data-theme") === "dark" ? "dark" : "light";
      setThemeIcon(themeBtn, cur);
      themeBtn.addEventListener("click", function () {
        var next = document.documentElement.getAttribute("data-theme") === "dark" ? "light" : "dark";
        applyTheme(next);
      });
    }

    // Sticky transparent header scroll transition on editorial homepage
    var siteHeader = document.getElementById("site-header");
    if (siteHeader && document.body.classList.contains("editorial-home")) {
      var updateHeaderScroll = function () {
        siteHeader.classList.toggle("scrolled", window.scrollY > 32);
      };
      updateHeaderScroll();
      window.addEventListener("scroll", updateHeaderScroll, { passive: true });
    }

    // Download modal with accessible focus return & trap
    var headerDownloadBtn = document.getElementById("header-download-btn");
    var modalBackdrop = document.getElementById("download-modal-backdrop");
    var modalCloseBtn = document.getElementById("modal-download-close");
    var lastDownloadTrigger = null;

    function openDownloadModal(e) {
      if (!modalBackdrop) return;
      if (e) e.preventDefault();
      lastDownloadTrigger = document.activeElement;
      modalBackdrop.classList.add("active");
      document.body.style.overflow = "hidden";
      if (modalCloseBtn) {
        modalCloseBtn.focus();
        requestAnimationFrame(function () {
          if (modalBackdrop.classList.contains("active")) modalCloseBtn.focus();
        });
      }
    }
    function closeDownloadModal() {
      if (!modalBackdrop || !modalBackdrop.classList.contains("active")) return;
      modalBackdrop.classList.remove("active");
      document.body.style.overflow = "";
      if (lastDownloadTrigger && typeof lastDownloadTrigger.focus === "function") {
        lastDownloadTrigger.focus();
      }
      lastDownloadTrigger = null;
    }
    if (headerDownloadBtn && modalBackdrop) {
      headerDownloadBtn.addEventListener("click", openDownloadModal);
    }
    if (modalCloseBtn) modalCloseBtn.addEventListener("click", closeDownloadModal);
    if (modalBackdrop) {
      modalBackdrop.addEventListener("click", function (e) {
        if (e.target === modalBackdrop) closeDownloadModal();
      });
    }

    // Web quick shopping basket state
    var basketMap = {};
    try {
      var rawBasket = localStorage.getItem(BASKET_KEY);
      if (rawBasket) basketMap = JSON.parse(rawBasket) || {};
    } catch (_) { basketMap = {}; }

    var basketBar = document.getElementById("web-basket-bar");
    var basketSummaryEl = document.getElementById("web-basket-summary");
    var basketOpenBtn = document.getElementById("web-basket-open");
    var headerBasketBtn = document.getElementById("header-basket-btn");
    var headerBasketCount = document.getElementById("header-basket-count");
    var basketModal = document.getElementById("basket-modal-backdrop");
    var basketModalClose = document.getElementById("basket-modal-close");
    var basketModalList = document.getElementById("basket-modal-list");
    var basketModalTotals = document.getElementById("basket-modal-totals");
    var basketClearBtn = document.getElementById("basket-clear-btn");
    var basketDownloadCta = document.getElementById("basket-download-cta");
    var basketWhatsappBtn = document.getElementById("basket-whatsapp-btn");
    var mobileAppNudge = document.getElementById("mobile-app-nudge");
    var mobileNudgeDownload = document.getElementById("mobile-nudge-download");
    var mobileNudgeDismiss = document.getElementById("mobile-nudge-dismiss");
    var downloadSectionEl = document.getElementById("descarca");
    var NUDGE_DISMISSED_KEY = "pm_nudge_dismissed_v1";

    function isNudgeDismissed() {
      try { return sessionStorage.getItem(NUDGE_DISMISSED_KEY) === "1"; } catch (_) { return false; }
    }

    function updateMobileAppNudge() {
      if (!mobileAppNudge) return;
      var hasBasketItems = Object.keys(basketMap).length > 0;
      if (hasBasketItems || isNudgeDismissed()) {
        mobileAppNudge.hidden = true;
        return;
      }
      var pastDownload = false;
      if (downloadSectionEl) {
        var rect = downloadSectionEl.getBoundingClientRect();
        pastDownload = rect.bottom < 40;
      } else {
        pastDownload = window.scrollY > 560;
      }
      mobileAppNudge.hidden = !pastDownload;
    }

    function saveBasket() {
      try { localStorage.setItem(BASKET_KEY, JSON.stringify(basketMap)); } catch (_) {}
    }

    function renderBasketUI() {
      var items = Object.keys(basketMap).map(function (k) { return basketMap[k]; });
      var totalNow = 0;
      var totalSave = 0;
      items.forEach(function (it) {
        var nowP = Number(it.promo_price || 0);
        var oldP = Number(it.regular_price || nowP);
        totalNow += nowP;
        if (oldP > nowP) totalSave += (oldP - nowP);
      });
      if (headerBasketCount) {
        headerBasketCount.textContent = String(items.length);
        headerBasketCount.hidden = items.length === 0;
      }
      if (basketBar && basketSummaryEl) {
        if (items.length === 0) {
          basketBar.hidden = true;
        } else {
          basketBar.hidden = false;
          basketSummaryEl.textContent =
            items.length + (items.length === 1 ? " produs" : " produse") +
            " · " + formatLei(totalNow) +
            (totalSave > 0 ? " (Economisești " + formatLei(totalSave) + ")" : "");
        }
      }
      if (basketModalList && basketModalTotals) {
        basketModalTotals.textContent = items.length
          ? "Total estimat: " + formatLei(totalNow) + " · Economie totală: " + formatLei(totalSave)
          : "Coșul tău este gol. Adaugă oferte apăsând „+ Coș”.";
        basketModalList.replaceChildren();
        items.forEach(function (it) {
          var li = document.createElement("li");
          li.className = "basket-list-item";
          var left = document.createElement("div");
          var strong = document.createElement("strong");
          strong.textContent = it.title || it.product || "Produs";
          var meta = document.createElement("div");
          meta.style.color = "var(--ink-secondary)";
          meta.style.fontSize = "0.78rem";
          meta.textContent = (it.chain_name || "") + (it.city ? " · " + it.city : "") + " · " + formatLei(it.promo_price);
          left.appendChild(strong);
          left.appendChild(meta);
          var rm = document.createElement("button");
          rm.type = "button";
          rm.className = "basket-remove-btn";
          rm.setAttribute("aria-label", "Elimină din coș");
          rm.textContent = "✕";
          rm.addEventListener("click", function () {
            delete basketMap[it.id];
            saveBasket();
            renderBasketUI();
            if (typeof window.__promoroRerenderDeals === "function") window.__promoroRerenderDeals();
          });
          li.appendChild(left);
          li.appendChild(rm);
          basketModalList.appendChild(li);
        });
      }
      if (basketWhatsappBtn) {
        basketWhatsappBtn.hidden = items.length === 0;
      }
      updateMobileAppNudge();
    }

    var lastBasketTrigger = null;
    function closeBasketModal() {
      if (!basketModal || !basketModal.classList.contains("active")) return;
      basketModal.classList.remove("active");
      document.body.style.overflow = "";
      if (lastBasketTrigger && typeof lastBasketTrigger.focus === "function") {
        lastBasketTrigger.focus();
      }
      lastBasketTrigger = null;
    }
    function openBasketModal() {
      if (!basketModal) return;
      lastBasketTrigger = document.activeElement;
      renderBasketUI();
      basketModal.classList.add("active");
      document.body.style.overflow = "hidden";
      if (basketModalClose) {
        basketModalClose.focus();
        requestAnimationFrame(function () {
          if (basketModal.classList.contains("active")) basketModalClose.focus();
        });
      }
    }
    if (basketOpenBtn && basketModal) {
      basketOpenBtn.addEventListener("click", openBasketModal);
    }
    if (headerBasketBtn && basketModal) {
      headerBasketBtn.addEventListener("click", openBasketModal);
    }
    if (basketModalClose) basketModalClose.addEventListener("click", closeBasketModal);
    if (basketModal) {
      basketModal.addEventListener("click", function (e) {
        if (e.target === basketModal) closeBasketModal();
      });
    }
    if (basketClearBtn) {
      basketClearBtn.addEventListener("click", function () {
        basketMap = {};
        saveBasket();
        renderBasketUI();
        closeBasketModal();
        if (typeof window.__promoroRerenderDeals === "function") window.__promoroRerenderDeals();
      });
    }
    if (basketDownloadCta) {
      basketDownloadCta.addEventListener("click", closeBasketModal);
    }
    if (basketWhatsappBtn) {
      basketWhatsappBtn.addEventListener("click", function () {
        var items = Object.keys(basketMap).map(function (k) { return basketMap[k]; });
        if (!items.length) return;
        var totalNow = 0;
        var totalSave = 0;
        var lines = [];
        items.forEach(function (it) {
          var nowP = Number(it.promo_price || 0);
          var oldP = Number(it.regular_price || nowP);
          totalNow += nowP;
          if (oldP > nowP) totalSave += (oldP - nowP);
          var name = it.title || it.product || "Produs";
          var store = it.chain_name ? " (" + it.chain_name + ")" : "";
          lines.push("• " + name + store + " — " + formatLei(nowP));
        });
        var header = totalSave > 0
          ? "🛒 Lista mea PromoMAPS (economisesc " + formatLei(totalSave) + "):"
          : "🛒 Lista mea PromoMAPS:";
        var text = header + "\n" + lines.join("\n") +
          "\n\nTotal: " + formatLei(totalNow) +
          "\n📲 Descarcă aplicația gratuită PromoMAPS:\nhttps://promomaps.web.app/#descarca";
        window.open("https://wa.me/?text=" + encodeURIComponent(text), "_blank", "noopener,noreferrer");
      });
    }
    if (mobileNudgeDownload) {
      mobileNudgeDownload.addEventListener("click", openDownloadModal);
    }
    if (mobileNudgeDismiss) {
      mobileNudgeDismiss.addEventListener("click", function () {
        try { sessionStorage.setItem(NUDGE_DISMISSED_KEY, "1"); } catch (_) {}
        if (mobileAppNudge) mobileAppNudge.hidden = true;
      });
    }
    if (mobileAppNudge) {
      var nudgeTicking = false;
      window.addEventListener("scroll", function () {
        if (nudgeTicking) return;
        nudgeTicking = true;
        requestAnimationFrame(function () {
          nudgeTicking = false;
          updateMobileAppNudge();
        });
      }, { passive: true });
      updateMobileAppNudge();
    }

    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") {
        closeDownloadModal();
        closeBasketModal();
        return;
      }
      if (e.key === "Tab") {
        var activeModal = (modalBackdrop && modalBackdrop.classList.contains("active"))
          ? modalBackdrop
          : ((basketModal && basketModal.classList.contains("active")) ? basketModal : null);
        if (!activeModal) return;
        var focusables = Array.prototype.slice.call(
          activeModal.querySelectorAll("a[href], button:not([disabled]), input:not([disabled]), [tabindex]:not([tabindex='-1'])")
        );
        if (!focusables.length) return;
        var first = focusables[0];
        var last = focusables[focusables.length - 1];
        if (e.shiftKey && document.activeElement === first) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && document.activeElement === last) {
          e.preventDefault();
          first.focus();
        }
      }
    });

    renderBasketUI();

    // Interactive 42-city Live Deals Explorer on Home Page
    var previewEl = document.getElementById("live-deals-grid");
    var statsEl = document.getElementById("live-catalog-stats");
    var searchInput = document.getElementById("explorer-search");
    var heroSearchForm = document.getElementById("hero-quick-search-form");
    var heroSearchInput = document.getElementById("hero-search-input");
    var citySelect = document.getElementById("explorer-city");
    var sortSelect = document.getElementById("explorer-sort");
    var countEl = document.getElementById("explorer-count");
    var resetBtn = document.getElementById("explorer-reset");
    var loadMoreBtn = document.getElementById("explorer-load-more");
    var citiesGridEl = document.getElementById("romania-cities-grid");

    if (previewEl) {
      var state = {
        allDeals: [],
        featuredDeals: [],
        cityShards: {},
        cityMetaByName: {},
        disabledSet: new Set(),
        fullCatalogLoaded: false,
        fullCatalogPromise: null,
        city: (function () {
          var qCity = new URLSearchParams(location.search).get("city");
          if (qCity) return qCity;
          return (document.body && document.body.getAttribute("data-default-city")) || "all";
        })(),
        chain: (document.body && document.body.getAttribute("data-default-chain")) || "all",
        category: (document.body && document.body.getAttribute("data-default-category")) || "all",
        query: "",
        sort: "discount",
        visibleCount: 12
      };

      function filterValidPromos(list) {
        var todayStr = new Date().toISOString().slice(0, 10);
        return (list || []).filter(function (p) {
          return (!p.valid_to || String(p.valid_to).slice(0, 10) >= todayStr) &&
            !isDisabledChain(p, state.disabledSet);
        });
      }

      function ensureFullCatalogLoaded() {
        if (state.fullCatalogLoaded) return Promise.resolve(state.allDeals);
        if (state.fullCatalogPromise) return state.fullCatalogPromise;
        state.fullCatalogPromise = fetch("/catalog/promotions-full.json")
          .then(function (r) { return r.ok ? r.json() : fetch("/catalog/promotions.json").then(function (r2) { return r2.ok ? r2.json() : null; }); })
          .then(function (data) {
            if (data && Array.isArray(data.promotions)) {
              state.allDeals = filterValidPromos(data.promotions);
              state.fullCatalogLoaded = true;
            }
            return state.allDeals;
          })
          .catch(function () { return state.allDeals; })
          .finally(function () { state.fullCatalogPromise = null; });
        return state.fullCatalogPromise;
      }

      function ensureCityShardLoaded(cityName) {
        if (cityName === "all") return Promise.resolve();
        if (state.cityShards[cityName]) return Promise.resolve(state.cityShards[cityName]);
        if (state.fullCatalogLoaded) {
          state.cityShards[cityName] = state.allDeals.filter(function (p) { return p.city === cityName; });
          return Promise.resolve(state.cityShards[cityName]);
        }
        var meta = state.cityMetaByName[cityName];
        if (!meta || !meta.url) {
          return ensureFullCatalogLoaded().then(function () {
            state.cityShards[cityName] = state.allDeals.filter(function (p) { return p.city === cityName; });
          });
        }
        return fetch(meta.url)
          .then(function (r) { return r.ok ? r.json() : null; })
          .then(function (shard) {
            if (shard && Array.isArray(shard.promotions)) {
              state.cityShards[cityName] = filterValidPromos(shard.promotions);
            }
          })
          .catch(function () {
            return ensureFullCatalogLoaded();
          });
      }

      function getActivePool() {
        if (state.city !== "all") {
          if (state.cityShards[state.city]) return state.cityShards[state.city];
          if (state.fullCatalogLoaded) return state.allDeals;
          return state.featuredDeals;
        }
        return state.fullCatalogLoaded ? state.allDeals : state.featuredDeals;
      }

      function getFilteredDeals() {
        var q = normalizeRo(state.query.trim());
        var pool = getActivePool();
        var filtered = pool.filter(function (p) {
          if (state.city !== "all" && p.city !== state.city) return false;
          if (state.chain !== "all" && p.chain_name !== state.chain) return false;
          if (state.category !== "all" && (p.category || "groceries") !== state.category) return false;
          if (q) {
            var hay = normalizeRo((p.title || "") + " " + (p.product || "") + " " + (p.chain_name || "") + " " + (p.city || ""));
            if (hay.indexOf(q) === -1) return false;
          }
          return true;
        });

        // Deduplicate by title+chain when viewing "all cities" so results show diverse products first
        if (state.city === "all") {
          var seen = {};
          filtered = filtered.filter(function (p) {
            var k = (p.chain_name || "") + "::" + normalizeRo(p.title || p.product || "");
            if (seen[k]) return false;
            seen[k] = true;
            return true;
          });
        }

        filtered.sort(function (a, b) {
          if (state.sort === "price_asc") {
            return Number(a.promo_price || 9999) - Number(b.promo_price || 9999);
          }
          if (state.sort === "savings") {
            var sa = Number(a.regular_price || 0) - Number(a.promo_price || 0);
            var sb = Number(b.regular_price || 0) - Number(b.promo_price || 0);
            return sb - sa;
          }
          if (state.sort === "expiry") {
            return String(a.valid_to || "9999").localeCompare(String(b.valid_to || "9999"));
          }
          return Number(b.discount_pct || 0) - Number(a.discount_pct || 0);
        });
        return filtered;
      }

      function renderDeals() {
        var filtered = getFilteredDeals();
        var hasFilters = state.city !== "all" || state.chain !== "all" || state.category !== "all" || state.query.trim() !== "";
        if (resetBtn) resetBtn.hidden = !hasFilters;

        if (countEl) {
          countEl.textContent = filtered.length === 0
            ? "Nicio ofertă găsită pentru filtrele alese."
            : "Afișăm " + Math.min(state.visibleCount, filtered.length) + " din " + filtered.length +
              (state.city === "all" ? " produse unice la reducere (toată România)" : " oferte active în " + displayCityName(state.city));
        }

        previewEl.replaceChildren();
        if (!filtered.length) {
          var empty = document.createElement("div");
          empty.className = "card";
          empty.style.gridColumn = "1 / -1";
          empty.style.textAlign = "center";
          var emptyMsg = document.createElement("p");
          emptyMsg.style.margin = "0 0 14px";
          emptyMsg.textContent = "Nu am găsit oferte pentru criteriile selectate. Încearcă alt cuvânt sau resetează filtrele.";
          empty.appendChild(emptyMsg);
          var emptyReset = document.createElement("button");
          emptyReset.type = "button";
          emptyReset.className = "bmw-btn bmw-btn-outline-dark bmw-btn-sm";
          emptyReset.textContent = "Resetează filtrele";
          emptyReset.addEventListener("click", function () {
            if (resetBtn) resetBtn.click();
          });
          empty.appendChild(emptyReset);
          previewEl.appendChild(empty);
          if (loadMoreBtn) loadMoreBtn.hidden = true;
          return;
        }

        var slice = filtered.slice(0, state.visibleCount);
        slice.forEach(function (p, idx) {
          var card = document.createElement("article");
          card.className = "deal-card";

          // Copyright-safe: render strictly first-party PromoMAPS studio visuals only.
          if (isAuthorizedFirstPartyImage(p.image_url)) {
            var mediaWrap = document.createElement("a");
            mediaWrap.className = "deal-card-media";
            mediaWrap.href = "/p/" + encodeURIComponent(p.id);
            mediaWrap.setAttribute("aria-label", p.title || p.product || "Ofertă PromoMAPS");

            var mediaImg = document.createElement("img");
            mediaImg.src = p.image_url.trim();
            mediaImg.alt = (p.title || p.product || "Produs") + " (imagine ilustrativă)";
            mediaImg.width = 512;
            mediaImg.height = 512;
            mediaImg.decoding = "async";
            mediaImg.loading = idx < 6 ? "eager" : "lazy";
            mediaImg.addEventListener("error", function () {
              mediaWrap.remove();
            });
            mediaWrap.appendChild(mediaImg);

            var mediaTag = document.createElement("span");
            mediaTag.className = "deal-media-tag";
            mediaTag.textContent = "Imagine ilustrativă";
            mediaWrap.appendChild(mediaTag);

            card.appendChild(mediaWrap);
          }

          var badgesRow = document.createElement("div");
          badgesRow.className = "deal-badges-row";
          var discBadge = document.createElement("span");
          discBadge.className = "badge-ok";
          discBadge.textContent = "-" + Math.round(p.discount_pct || 0) + "%";
          var chainBadge = document.createElement("span");
          chainBadge.className = chainCssClass(p.chain_name);
          chainBadge.textContent = p.chain_name || "Magazin";
          badgesRow.appendChild(discBadge);
          badgesRow.appendChild(chainBadge);
          card.appendChild(badgesRow);

          var title = document.createElement("h3");
          var titleLink = document.createElement("a");
          titleLink.href = "/p/" + encodeURIComponent(p.id);
          titleLink.textContent = p.title || p.product || "Ofertă PromoMAPS";
          titleLink.style.color = "inherit";
          titleLink.style.textDecoration = "none";
          title.appendChild(titleLink);
          card.appendChild(title);

          if (p.promo_price != null) {
            var priceRow = document.createElement("div");
            priceRow.className = "price-row";
            var now = document.createElement("span");
            now.className = "price-now";
            now.textContent = formatLei(p.promo_price);
            priceRow.appendChild(now);
            if (p.regular_price != null && Number(p.regular_price) > Number(p.promo_price)) {
              var old = document.createElement("span");
              old.className = "price-old";
              old.textContent = formatLei(p.regular_price);
              priceRow.appendChild(old);
            }
            card.appendChild(priceRow);

            var unitPriceText = computeUnitPrice(p.title || p.product, p.promo_price);
            if (unitPriceText) {
              var unitMeta = document.createElement("div");
              unitMeta.className = "deal-unit-price";
              unitMeta.textContent = unitPriceText + " (preț unitar estimat)";
              card.appendChild(unitMeta);
            }

            var saved = Number(p.regular_price || 0) - Number(p.promo_price || 0);
            if (saved > 0.05) {
              var saveChip = document.createElement("span");
              saveChip.className = "savings-chip";
              saveChip.textContent = "Economisești " + formatLei(saved);
              card.appendChild(saveChip);
            }
          }

          var store = document.createElement("div");
          store.className = "deal-store";
          store.textContent = (p.store_name || p.chain_name || "") +
            (p.valid_to ? " · Până la " + p.valid_to : "");
          card.appendChild(store);

          var actions = document.createElement("div");
          actions.className = "deal-card-actions";
          var inBasket = Boolean(basketMap[p.id]);
          var addBtn = document.createElement("button");
          addBtn.type = "button";
          addBtn.setAttribute("data-basket-id", p.id);
          addBtn.className = "btn-basket-add" + (inBasket ? " in-basket" : "");
          addBtn.textContent = inBasket ? "✓ În coș" : "+ Coș";
          addBtn.addEventListener("click", function () {
            var nowInBasket;
            if (basketMap[p.id]) {
              delete basketMap[p.id];
              nowInBasket = false;
            } else {
              basketMap[p.id] = {
                id: p.id,
                title: p.title || p.product,
                chain_name: p.chain_name,
                city: p.city,
                promo_price: p.promo_price,
                regular_price: p.regular_price
              };
              nowInBasket = true;
            }
            addBtn.classList.toggle("in-basket", nowInBasket);
            addBtn.textContent = nowInBasket ? "✓ În coș" : "+ Coș";
            saveBasket();
            renderBasketUI();
          });

          var detailLink = document.createElement("a");
          detailLink.href = "/p/" + encodeURIComponent(p.id);
          detailLink.textContent = "Detalii →";
          detailLink.style.fontWeight = "600";
          detailLink.style.fontSize = "0.84rem";

          actions.appendChild(addBtn);
          actions.appendChild(detailLink);
          card.appendChild(actions);

          previewEl.appendChild(card);
        });

        if (loadMoreBtn) {
          var remaining = filtered.length - slice.length;
          var canExpandNationwide = state.city === "all" && !state.fullCatalogLoaded;
          loadMoreBtn.hidden = remaining <= 0 && !canExpandNationwide;
          if (remaining > 0) {
            loadMoreBtn.textContent = "Încarcă mai multe oferte (încă " + remaining + ")";
          } else if (canExpandNationwide) {
            loadMoreBtn.textContent = "Încarcă toate ofertele din România";
          }
        }
      }

      window.__promoroRerenderDeals = function () {
        previewEl.querySelectorAll("button[data-basket-id]").forEach(function (btn) {
          var bid = btn.getAttribute("data-basket-id");
          var inB = Boolean(bid && basketMap[bid]);
          btn.classList.toggle("in-basket", inB);
          btn.textContent = inB ? "✓ În coș" : "+ Coș";
        });
      };

      var searchDebounceTimer = null;
      function scheduleSearchRender() {
        if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
        searchDebounceTimer = setTimeout(function () {
          state.visibleCount = 12;
          if (state.city === "all" && !state.fullCatalogLoaded &&
              (state.query.trim() || state.chain !== "all" || state.category !== "all")) {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        }, 140);
      }

      // Wire controls
      if (searchInput) {
        searchInput.addEventListener("input", function () {
          state.query = searchInput.value || "";
          if (heroSearchInput && heroSearchInput.value !== state.query) {
            heroSearchInput.value = state.query;
          }
          scheduleSearchRender();
        });
      }
      if (heroSearchInput) {
        heroSearchInput.addEventListener("input", function () {
          state.query = heroSearchInput.value || "";
          if (searchInput && searchInput.value !== state.query) {
            searchInput.value = state.query;
          }
          scheduleSearchRender();
        });
      }
      if (heroSearchForm) {
        heroSearchForm.addEventListener("submit", function (e) {
          e.preventDefault();
          if (heroSearchInput) {
            state.query = heroSearchInput.value || "";
            if (searchInput) searchInput.value = state.query;
          }
          state.visibleCount = 12;
          var scrollAndRender = function () {
            if (state.chain !== "all" || state.category !== "all") {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
            var target = document.getElementById("oferte-azi");
            if (target) target.scrollIntoView({ behavior: "smooth" });
          };
          if (state.city === "all" && state.query.trim() && !state.fullCatalogLoaded) {
            ensureFullCatalogLoaded().then(scrollAndRender);
          } else {
            scrollAndRender();
          }
        });
      }
      if (citySelect) {
        citySelect.addEventListener("change", function () {
          state.city = citySelect.value || "all";
          state.visibleCount = 12;
          updateActiveCityChips();
          if (state.city !== "all") {
            ensureCityShardLoaded(state.city).then(renderDeals);
          } else if ((state.chain !== "all" || state.category !== "all" || state.query.trim()) && !state.fullCatalogLoaded) {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        });
      }
      if (sortSelect) {
        sortSelect.addEventListener("change", function () {
          state.sort = sortSelect.value || "discount";
          renderDeals();
        });
      }
      document.querySelectorAll("#chain-pills .filter-pill").forEach(function (btn) {
        btn.addEventListener("click", function () {
          document.querySelectorAll("#chain-pills .filter-pill").forEach(function (b) { b.classList.remove("active"); });
          btn.classList.add("active");
          state.chain = btn.getAttribute("data-chain") || "all";
          state.visibleCount = 12;
          if (state.city === "all" && state.chain !== "all" && !state.fullCatalogLoaded) {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        });
      });
      document.querySelectorAll("#category-pills .filter-pill").forEach(function (btn) {
        btn.addEventListener("click", function () {
          document.querySelectorAll("#category-pills .filter-pill").forEach(function (b) { b.classList.remove("active"); });
          btn.classList.add("active");
          state.category = btn.getAttribute("data-category") || "all";
          state.visibleCount = 12;
          if (state.city === "all" && state.category !== "all" && !state.fullCatalogLoaded) {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        });
      });
      if (resetBtn) {
        resetBtn.addEventListener("click", function () {
          state.city = "all";
          state.chain = "all";
          state.category = "all";
          state.query = "";
          state.visibleCount = 12;
          if (searchInput) searchInput.value = "";
          if (heroSearchInput) heroSearchInput.value = "";
          if (citySelect) citySelect.value = "all";
          document.querySelectorAll("#chain-pills .filter-pill, #category-pills .filter-pill").forEach(function (b) {
            b.classList.toggle("active", b.getAttribute("data-chain") === "all" || b.getAttribute("data-category") === "all");
          });
          updateActiveCityChips();
          renderDeals();
        });
      }
      if (loadMoreBtn) {
        loadMoreBtn.addEventListener("click", function () {
          state.visibleCount += 12;
          if (state.city === "all" && !state.fullCatalogLoaded) {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        });
      }

      function updateActiveCityChips() {
        if (!citiesGridEl) return;
        citiesGridEl.querySelectorAll(".city-chip").forEach(function (chip) {
          chip.classList.toggle("active", chip.getAttribute("data-city") === state.city);
        });
      }

      // Fetch compact sharded index (~5 KB gzip instead of 97 KB nationwide) + kill-switch config.
      // Per-city shards (/catalog/cities/<slug>.json, ~3 KB gzip) load on demand when a city is clicked.
      Promise.all([
        fetch("/catalog/index.json").then(function (r) { return r.ok ? r.json() : null; }),
        fetchDisabledChains()
      ])
        .then(function (res) {
          var indexData = res[0];
          var disabledSet = res[1] || new Set();
          state.disabledSet = disabledSet;

          if (!indexData || !Array.isArray(indexData.cities)) {
            return ensureFullCatalogLoaded().then(function () { renderDeals(); });
          }

          var featuredList = filterValidPromos(indexData.featured || []);
          state.featuredDeals = featuredList;

          var sortedCities = indexData.cities.slice().sort(function (a, b) {
            return String(a.name || "").localeCompare(String(b.name || ""), "ro");
          });
          var totalDeals = Number(indexData.active_verified || featuredList.length);
          var storeCount = Number(indexData.stores_covered || 0);
          sortedCities.forEach(function (c) {
            state.cityMetaByName[c.name] = c;
          });

          var heroLiveBadge = document.getElementById("hero-live-badge");
          var heroSubhead = document.getElementById("hero-subhead");
          var specFootnote = document.getElementById("spec-footnote-text");
          document.querySelectorAll('[data-kpi="cities"], #kpi-cities').forEach(function (el) {
            el.textContent = String(sortedCities.length);
          });
          document.querySelectorAll('[data-kpi="deals"], #kpi-deals').forEach(function (el) {
            el.textContent = String(totalDeals);
          });
          if (storeCount > 0) {
            document.querySelectorAll('[data-kpi="stores"], #kpi-stores').forEach(function (el) {
              el.textContent = storeCount + "+";
            });
          }
          if (heroLiveBadge) {
            heroLiveBadge.textContent = "Toată România · " + sortedCities.length + " orașe · actualizat zilnic";
          }
          if (heroSubhead) {
            heroSubhead.textContent =
              totalDeals + " oferte verificate azi în " + sortedCities.length +
              " de orașe din Kaufland, Lidl, Auchan, Carrefour și Penny — gratuit, fără cont.";
          }
          if (specFootnote) {
            specFootnote.textContent =
              "PromoMAPS v1.0.3 România · Acoperire: " + sortedCities.length +
              " orașe (toate cele 41 de județe + București) · " + totalDeals +
              " oferte active azi · " + storeCount +
              "+ magazine pe hartă · Actualizat zilnic din oferte publice · 100% gratuit, fără reclame.";
          }
          if (statsEl) {
            var freshText = formatFreshnessRo(indexData.generated_at || indexData.actualised_at);
            statsEl.textContent =
              totalDeals + " reduceri active în " + sortedCities.length +
              " orașe" + (freshText ? " · Actualizat: " + freshText : "") + " · Prețul și stocul de la raft prevalează.";
          }

          // Hydrate Full-Bleed Dark Spotlight Banner with today's top verified offer
          var topDeal = featuredList.slice().sort(function (a, b) {
            return Number(b.discount_pct || 0) - Number(a.discount_pct || 0);
          })[0];
          if (topDeal) {
            var spKicker = document.getElementById("spotlight-kicker");
            var spTitle = document.getElementById("spotlight-title");
            var spStore = document.getElementById("spotlight-store");
            var spNow = document.getElementById("spotlight-now");
            var spOld = document.getElementById("spotlight-old");
            var spLink = document.getElementById("spotlight-link");
            var spTag = document.getElementById("spotlight-tag");
            var spImg = document.getElementById("spotlight-img");
            if (spKicker) spKicker.textContent = "Oferta zilei · " + (topDeal.chain_name || "Verificat");
            if (spTitle) spTitle.textContent = topDeal.title || topDeal.product || "Ofertă PromoMAPS";
            if (spStore) {
              var safeDate = topDeal.valid_to ? String(topDeal.valid_to).replace(/-/g, "\u2011") : "";
              spStore.textContent = (topDeal.store_name || topDeal.chain_name || "") + (safeDate ? " · Valabil până la " + safeDate : "");
            }
            if (spNow) spNow.textContent = formatLei(topDeal.promo_price);
            if (spOld) spOld.textContent = topDeal.regular_price ? formatLei(topDeal.regular_price) : "";
            if (spLink && topDeal.id) spLink.href = "/p/" + encodeURIComponent(topDeal.id);
            if (spTag) spTag.textContent = "-" + Math.round(topDeal.discount_pct || 0) + "% · " + (topDeal.chain_name || "");
            if (spImg && isAuthorizedFirstPartyImage(topDeal.image_url)) {
              var spVisual = document.getElementById("spotlight-visual");
              spImg.src = topDeal.image_url.trim();
              spImg.alt = (topDeal.title || topDeal.product || "Ofertă de top PromoMAPS") + " (imagine ilustrativă)";
              if (spVisual && !document.getElementById("spotlight-illus-tag")) {
                var spIllus = document.createElement("span");
                spIllus.id = "spotlight-illus-tag";
                spIllus.className = "deal-media-tag";
                spIllus.textContent = "Imagine ilustrativă";
                spVisual.appendChild(spIllus);
              }
              spImg.addEventListener("error", function () {
                spImg.src = "/assets/promomap-logo-512.webp";
                var existingTag = document.getElementById("spotlight-illus-tag");
                if (existingTag) existingTag.remove();
              }, { once: true });
            }
          }

          // Populate City Selector Dropdown
          if (citySelect) {
            citySelect.replaceChildren();
            var optAll = document.createElement("option");
            optAll.value = "all";
            optAll.textContent = "Toate cele " + sortedCities.length + " de orașe";
            citySelect.appendChild(optAll);
            sortedCities.forEach(function (c) {
              var opt = document.createElement("option");
              opt.value = c.name;
              opt.textContent = displayCityName(c.name) + " (" + c.deals + " oferte)";
              citySelect.appendChild(opt);
            });
          }

          // Populate 42-County Romania Crawlable City Links
          if (citiesGridEl) {
            citiesGridEl.replaceChildren();
            sortedCities.forEach(function (c) {
              var cityName = c.name;
              var chip = document.createElement("a");
              chip.className = "city-chip";
              chip.href = "/oras/" + encodeURIComponent(c.slug) + ".html";
              chip.setAttribute("data-city", cityName);
              var nameSpan = document.createElement("span");
              nameSpan.textContent = displayCityName(cityName);
              var cntSpan = document.createElement("span");
              cntSpan.className = "city-chip-count";
              cntSpan.textContent = String(c.deals);
              chip.appendChild(nameSpan);
              chip.appendChild(cntSpan);
              citiesGridEl.appendChild(chip);
            });
          }

          if (state.city !== "all") {
            if (!state.cityMetaByName[state.city]) {
              var normWanted = normalizeRo(state.city);
              var matchedCity = sortedCities.find(function (c) {
                return normalizeRo(c.name) === normWanted ||
                  normalizeRo(displayCityName(c.name)) === normWanted ||
                  normalizeRo(c.slug) === normWanted;
              });
              state.city = matchedCity ? matchedCity.name : "all";
            }
            if (citySelect && state.city !== "all") {
              citySelect.value = state.city;
            }
            updateActiveCityChips();
          }

          if (state.city !== "all") {
            ensureCityShardLoaded(state.city).then(renderDeals);
          } else if (state.chain !== "all" || state.category !== "all") {
            ensureFullCatalogLoaded().then(renderDeals);
          } else {
            renderDeals();
          }
        })
        .catch(function () {});
    }

    // Hydrate /status.html live catalog metadata from lightweight index.json (~5 KB gzip)
    var statusMetaEl = document.getElementById("status-catalog-meta");
    if (statusMetaEl) {
      fetch("/catalog/index.json")
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (d) {
          if (!d) return;
          var count = d.active_verified || 0;
          var cities = d.cities_covered || 42;
          statusMetaEl.textContent =
            "Catalog live activ: " + count + " oferte verificate în " + cities +
            " orașe · Versiune feed: " + (d.catalog_version || "curentă") + ".";
        })
        .catch(function () {});
    }

    // Hydrate /p/<id> shared deal page
    var dealTitleEl = document.getElementById("deal-title");
    var dealBadgeEl = document.getElementById("deal-badge");
    var dealMetaEl = document.getElementById("deal-meta");
    if (dealTitleEl && dealBadgeEl && dealMetaEl) {
      var parts = location.pathname.split("/").filter(Boolean);
      var rawDealId = new URLSearchParams(location.search).get("id") || parts[parts.length - 1] || "";
      var dealId = /^[a-zA-Z0-9_-]{4,80}$/.test(rawDealId) ? rawDealId : "";
      if (!dealId && rawDealId && rawDealId !== "p" && rawDealId !== "index.html") {
        dealBadgeEl.textContent = "Ofertă indisponibilă";
        dealTitleEl.textContent = "Link invalid sau ofertă expirată";
        dealMetaEl.textContent = "Revino pe pagina principală PromoMAPS pentru a vedea reducerile active de astăzi.";
      } else if (dealId && dealId !== "p" && dealId !== "index.html") {
        Promise.all([
          fetch("/catalog/promotions-full.json").then(function (r) { return r.ok ? r.json() : fetch("/catalog/promotions.json").then(function (r2) { return r2.ok ? r2.json() : null; }); }),
          fetchDisabledChains()
        ])
          .then(function (res) {
            var data = res[0];
            var disabledSet = res[1];
            if (!data || !Array.isArray(data.promotions)) return;
            var activePromos = data.promotions.filter(function (p) {
              return !isDisabledChain(p, disabledSet);
            });
            var match = activePromos.find(function (p) { return p.id === dealId; });
            var isFallback = false;
            if (!match) {
              match = activePromos.find(function (p) { return p.city === "Satu Mare"; }) || activePromos[0];
              isFallback = true;
            }
            if (!match) {
              dealBadgeEl.textContent = "Ofertă actualizată";
              dealMetaEl.textContent = "Deschide PromoMAPS pentru a vedea reducerile active de azi din magazinele de lângă tine.";
              return;
            }
            dealTitleEl.textContent = match.title || match.product || "Ofertă PromoMAPS";
            dealBadgeEl.textContent = isFallback
              ? "Ofertă actualizată · " + (match.chain_name || "Magazin")
              : "-" + Math.round(match.discount_pct || 0) + "% · " + (match.chain_name || "Magazin");

            var saved = Number(match.regular_price || 0) - Number(match.promo_price || 0);
            var saveEl = document.getElementById("deal-savings");
            if (saveEl && saved > 0.05) {
              saveEl.textContent = "Economisești " + formatLei(saved);
              saveEl.hidden = false;
            }

            // Copyright-safe: render strictly verified first-party PromoMAPS studio visual on /p/<id>.
            var imgBox = document.getElementById("deal-image-box");
            if (imgBox && isAuthorizedFirstPartyImage(match.image_url)) {
              imgBox.replaceChildren();
              var heroImg = document.createElement("img");
              heroImg.src = match.image_url.trim();
              heroImg.alt = (match.title || match.product || "Produs") + " (imagine ilustrativă)";
              heroImg.width = 512;
              heroImg.height = 512;
              heroImg.decoding = "async";
              heroImg.addEventListener("error", function () {
                imgBox.style.display = "none";
              });
              imgBox.appendChild(heroImg);
              var heroTag = document.createElement("span");
              heroTag.className = "deal-media-tag";
              heroTag.textContent = "Imagine ilustrativă";
              imgBox.appendChild(heroTag);
              imgBox.style.display = "flex";
            }
            if (match.promo_price != null) {
              var pr = document.getElementById("deal-prices");
              if (pr) {
                pr.replaceChildren();
                var now = document.createElement("span");
                now.className = "price-now";
                now.textContent = formatLei(match.promo_price);
                pr.appendChild(now);
                if (match.regular_price != null && Number(match.regular_price) > Number(match.promo_price)) {
                  var old = document.createElement("span");
                  old.className = "price-old";
                  old.textContent = formatLei(match.regular_price);
                  pr.appendChild(old);
                }
                var dealUnit = computeUnitPrice(match.title || match.product, match.promo_price);
                if (dealUnit) {
                  var uSpan = document.createElement("span");
                  uSpan.className = "deal-unit-price";
                  uSpan.style.marginBottom = "0";
                  uSpan.textContent = "(" + dealUnit + ")";
                  pr.appendChild(uSpan);
                }
                pr.style.display = "flex";
              }
            }
            var details = [];
            if (match.store_name) details.push(match.store_name);
            if (match.store_address) details.push(match.store_address);
            var hrs = formatOpeningHoursRo(match.opening_hours);
            if (hrs) details.push("Program: " + hrs);
            if (match.valid_to) details.push("Valabil până la " + String(match.valid_to).replace(/-/g, "\u2011"));
            var verifiedStamp = formatFreshnessRo(match.last_verified_at || data.generated_at);
            if (verifiedStamp) details.push("Verificat: " + verifiedStamp);
            dealMetaEl.textContent = details.join(" · ");

            var dealTermsEl = document.getElementById("deal-terms-note");
            if (dealTermsEl && match.terms) {
              dealTermsEl.textContent = match.terms;
            }
            var dealReportBtn = document.getElementById("deal-report-btn");
            if (dealReportBtn && match.id) {
              dealReportBtn.href = "/support.html?report=1&deal=" + encodeURIComponent(match.id) +
                "&title=" + encodeURIComponent(match.title || match.product || "") +
                "&store=" + encodeURIComponent(match.store_name || match.chain_name || "");
              dealReportBtn.hidden = false;
            }

            var directActions = document.getElementById("deal-direct-actions");
            var mapsBtn = document.getElementById("deal-maps-btn");
            var srcBtn = document.getElementById("deal-source-btn");
            if (directActions) {
              var hasAny = false;
              if (mapsBtn && match.latitude != null && match.longitude != null) {
                mapsBtn.href = "https://www.google.com/maps/search/?api=1&query=" +
                  encodeURIComponent(match.latitude + "," + match.longitude);
                hasAny = true;
              } else if (mapsBtn) {
                mapsBtn.hidden = true;
              }
              if (srcBtn && typeof match.source_url === "string" && match.source_url.indexOf("https://") === 0) {
                srcBtn.href = match.source_url;
                hasAny = true;
              } else if (srcBtn) {
                srcBtn.hidden = true;
              }
              directActions.hidden = !hasAny;
            }
          })
          .catch(function () {});
      }
    }

    // Hydrate /support.html 1-tap wrong-price / wrong-pin report panel
    var reportBox = document.getElementById("support-report-card");
    if (reportBox) {
      var sp = new URLSearchParams(location.search);
      if (sp.get("report") === "1" || sp.get("deal")) {
        var cleanParam = function (val, maxLen) {
          return String(val || "").replace(/[\u0000-\u001F\u007F]/g, " ").trim().slice(0, maxLen);
        };
        var rTitle = cleanParam(sp.get("title"), 120) || "Ofertă PromoMAPS";
        var rStore = cleanParam(sp.get("store"), 100) || "Magazin nespecificat";
        var rawDeal = cleanParam(sp.get("deal"), 64);
        var rDeal = /^[a-zA-Z0-9_-]{1,64}$/.test(rawDeal) ? rawDeal : "";
        var rSummary = document.getElementById("support-report-summary");
        var rMailBtn = document.getElementById("support-report-mailto");
        if (rSummary) {
          rSummary.textContent = rTitle + " · " + rStore + (rDeal ? " (ID: " + rDeal + ")" : "");
        }
        if (rMailBtn) {
          var subj = "Corectare preț / pin hartă: " + rTitle;
          var body = "Bună ziua,\n\nRaportez o discrepanță de preț, stoc sau locație pe hartă pentru:\n" +
            "- Produs: " + rTitle + "\n- Magazin: " + rStore + "\n- ID ofertă: " + rDeal + "\n- Detalii: ";
          rMailBtn.href = "mailto:support@promomap.ro?subject=" + encodeURIComponent(subj) + "&body=" + encodeURIComponent(body);
        }
        reportBox.hidden = false;
      }
    }

    // Unregister any old service workers so users always see latest live catalog/site
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.getRegistrations().then(function (regs) {
        regs.forEach(function (reg) { reg.unregister(); });
      }).catch(function () {});
    }
  });
})();
