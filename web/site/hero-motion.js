/* PromoMAPS — Scroll-Driven Basket Motion Hero & Top-Right Fast-Forward Engine */
(function () {
  "use strict";

  var track = document.getElementById("motion-hero");
  if (!track) return;

  var reducedMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var progressBar = document.getElementById("scroll-progress");
  var titleWrap = document.getElementById("hero-title-wrap");
  var basketCluster = document.getElementById("basket-cluster");
  var liveCounter = document.getElementById("live-counter");
  var priceLabel = document.getElementById("price-label");
  var priceNum = document.getElementById("price-num");
  var savingsPill = document.getElementById("savings-pill");
  var savingsPct = document.getElementById("savings-pct");
  var savingsVal = document.getElementById("savings-val");
  var sideReveal = document.getElementById("side-reveal");
  var scrollCue = document.getElementById("scroll-cue");
  var downloadSection = document.getElementById("descarca");
  var downloadBanner = document.getElementById("download-banner");
  var topDownloadBtn = document.getElementById("top-download-ff");
  var replayBtn = document.getElementById("replay-motion-btn");
  var brandTopLink = document.getElementById("brand-top-link");

  var leavingBills = Array.prototype.slice
    .call(document.querySelectorAll(".banknote[data-start]"))
    .map(function (el) {
      return {
        el: el,
        baseTransform: el.getAttribute("transform") || "",
        start: parseFloat(el.dataset.start),
        end: parseFloat(el.dataset.end),
        dx: parseFloat(el.dataset.dx),
        dy: parseFloat(el.dataset.dy),
        rot: parseFloat(el.dataset.rot),
      };
    });

  var START_PRICE = 248.9;
  var END_PRICE = 164.5;

  function clamp(v, min, max) {
    return Math.min(max, Math.max(min, v));
  }
  function easeOutCubic(t) {
    return 1 - Math.pow(1 - t, 3);
  }
  function easeInOutCubic(t) {
    return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
  }
  function formatLei(num) {
    return num.toFixed(2).replace(".", ",");
  }

  function renderProgress(p) {
    p = clamp(p, 0, 1);
    if (progressBar) {
      progressBar.style.transform = "scaleX(" + p + ")";
    }

    if (reducedMotion) {
      leavingBills.forEach(function (b) {
        b.el.style.opacity = "0";
      });
      return;
    }

    // 1. Peel all 13 overflowing banknotes smoothly across p: 0.02 -> 0.77
    for (var i = 0; i < leavingBills.length; i++) {
      var b = leavingBills[i];
      var local = clamp((p - b.start) / (b.end - b.start), 0, 1);
      var eased = easeOutCubic(local);
      var x = b.dx * eased;
      var y = b.dy * eased;
      var r = b.rot * eased;
      var op = local < 0.14 ? 1 : clamp(1 - (local - 0.14) / 0.86, 0, 1);
      b.el.setAttribute(
        "transform",
        b.baseTransform + " translate(" + x.toFixed(1) + ", " + y.toFixed(1) + ") rotate(" + r.toFixed(1) + ")"
      );
      b.el.style.opacity = op.toFixed(3);
    }

    // 2. Smoothly count down illustrative basket total (248,90 -> 164,50 lei)
    var priceT = easeInOutCubic(clamp((p - 0.04) / 0.7, 0, 1));
    var currentPrice = START_PRICE - (START_PRICE - END_PRICE) * priceT;
    var saved = START_PRICE - currentPrice;

    if (priceNum) priceNum.textContent = formatLei(currentPrice);
    if (priceLabel) {
      priceLabel.textContent =
        priceT > 0.65 ? "Cu PromoMAPS" : priceT > 0.1 ? "Cu reduceri aplicate\u2026" : "Exemplu co\u0219 s\u0103pt\u0103m\u00e2nal";
    }

    var isSaving = saved >= 1.5;
    if (savingsPill) savingsPill.classList.toggle("is-saving", isSaving);
    if (savingsPct && savingsVal) {
      if (isSaving) {
        var pct = Math.max(1, Math.round((saved / START_PRICE) * 100));
        savingsPct.textContent = "-" + pct + "%";
        savingsVal.textContent = "-" + formatLei(saved) + " lei";
      } else {
        savingsPct.textContent = "Pre\u021b standard";
        savingsVal.textContent = "5 lan\u021buri";
      }
    }

    // 3. Final Reveal Beat (p: 0.60 -> 0.90)
    var isDesktop = window.innerWidth > 920;
    var revealT = easeOutCubic(clamp((p - 0.6) / 0.3, 0, 1));

    var titleFadeOut = 1 - easeOutCubic(clamp((p - 0.56) / 0.24, 0, 1));
    if (titleWrap) {
      titleWrap.style.opacity = titleFadeOut.toFixed(3);
      titleWrap.style.transform = "translate3d(0, " + (-22 * (1 - titleFadeOut)).toFixed(1) + "px, 0)";
    }

    var counterOp = 1 - easeOutCubic(clamp((p - 0.58) / 0.16, 0, 1));
    if (liveCounter) {
      liveCounter.style.opacity = counterOp.toFixed(3);
      liveCounter.style.transform = "translate3d(0, " + (-12 * (1 - counterOp)).toFixed(1) + "px, 0)";
    }

    if (basketCluster && sideReveal) {
      if (isDesktop) {
        var shiftX = -165 * revealT;
        var shiftY = -28 * revealT;
        var scale = 1 - 0.04 * revealT;
        basketCluster.style.transform =
          "translate3d(" + shiftX.toFixed(1) + "px, " + shiftY.toFixed(1) + "px, 0) scale(" + scale.toFixed(3) + ")";
        sideReveal.style.transform =
          "translate3d(" + ((1 - revealT) * 72).toFixed(1) + "px, " + (-28 * revealT).toFixed(1) + "px, 0)";
      } else {
        var mShiftY = -148 * revealT;
        var mScale = 1 - 0.16 * revealT;
        basketCluster.style.transform =
          "translate3d(0, " + mShiftY.toFixed(1) + "px, 0) scale(" + mScale.toFixed(3) + ")";
        sideReveal.style.transform = "translate3d(" + ((1 - revealT) * 44).toFixed(1) + "px, 0, 0)";
      }

      sideReveal.style.opacity = revealT.toFixed(3);
      sideReveal.classList.toggle("is-interactive", revealT > 0.55);
    }

    if (scrollCue) {
      var cueOp = clamp(1 - p / 0.12, 0, 1);
      scrollCue.style.opacity = cueOp.toFixed(3);
      scrollCue.style.transform = "translate3d(0, " + (8 * (1 - cueOp)).toFixed(1) + "px, 0)";
    }
  }

  function computeScrollProgress() {
    var rect = track.getBoundingClientRect();
    var scrollable = track.offsetHeight - window.innerHeight;
    if (scrollable <= 0) return 1;
    return clamp(-rect.top / scrollable, 0, 1);
  }

  var rafPending = false;
  function onScroll() {
    if (rafPending) return;
    rafPending = true;
    requestAnimationFrame(function () {
      rafPending = false;
      renderProgress(computeScrollProgress());
    });
  }

  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("resize", onScroll, { passive: true });
  renderProgress(computeScrollProgress());

  // ==========================================================================
  // TOP-RIGHT "Descarcă gratuit" — 3-BEAT CINEMA FAST-FORWARD TO #descarca
  // ==========================================================================
  var ffRafId = null;

  function cancelFastForward() {
    if (ffRafId !== null) {
      cancelAnimationFrame(ffRafId);
      ffRafId = null;
      if (topDownloadBtn) topDownloadBtn.classList.remove("is-fast-forwarding");
    }
  }

  window.addEventListener("wheel", cancelFastForward, { passive: true });
  window.addEventListener("touchstart", cancelFastForward, { passive: true });

  function pulseDownloadBanner() {
    if (!downloadBanner) return;
    downloadBanner.classList.add("is-arrived");
    setTimeout(function () {
      downloadBanner.classList.remove("is-arrived");
    }, 1200);
  }

  function fastForwardToDownload(e) {
    if (e) e.preventDefault();
    if (!downloadSection) return;
    cancelFastForward();

    var targetY = downloadSection.getBoundingClientRect().top + window.scrollY - 84;
    if (reducedMotion) {
      window.scrollTo({ top: targetY, behavior: "auto" });
      return;
    }

    var startY = window.scrollY;
    var distance = targetY - startY;

    if (distance <= 40) {
      window.scrollTo({ top: targetY, behavior: "smooth" });
      pulseDownloadBanner();
      return;
    }

    var trackScrollable = Math.max(1, track.offsetHeight - window.innerHeight);
    var punchlineStartY = Math.min(targetY, track.offsetTop + trackScrollable * 0.88);
    var punchlineEndY = Math.min(targetY, track.offsetTop + trackScrollable * 0.98);
    var needsBeat = startY < punchlineStartY - 120;
    var totalDuration = needsBeat ? 2700 : 720;
    var t0 = performance.now();

    if (topDownloadBtn) topDownloadBtn.classList.add("is-fast-forwarding");

    function easeOutQuart(x) {
      return 1 - Math.pow(1 - x, 4);
    }

    function step(now) {
      var t = clamp((now - t0) / totalDuration, 0, 1);
      var nextY;

      if (!needsBeat) {
        nextY = startY + distance * easeInOutCubic(t);
      } else if (t < 0.4) {
        // 1) Brisk sweep through banknotes peeling out, decelerating smoothly into the reveal (~1.08s)
        var s1 = t / 0.4;
        nextY = startY + (punchlineStartY - startY) * easeInOutCubic(s1);
      } else if (t < 0.74) {
        // 2) Slow, readable cinematic glide across 88% -> 98% (~0.92s) so the viewer reads the punchline
        var s2 = (t - 0.4) / 0.34;
        nextY = punchlineStartY + (punchlineEndY - punchlineStartY) * easeOutQuart(s2);
      } else {
        // 3) Smooth ease-in-out departure (zero sudden whip) landing gently on #descarca (~0.70s)
        var s3 = (t - 0.74) / 0.26;
        nextY = punchlineEndY + (targetY - punchlineEndY) * easeInOutCubic(s3);
      }

      window.scrollTo(0, nextY);
      renderProgress(computeScrollProgress());

      if (t < 1) {
        ffRafId = requestAnimationFrame(step);
      } else {
        ffRafId = null;
        if (topDownloadBtn) topDownloadBtn.classList.remove("is-fast-forwarding");
        pulseDownloadBanner();
      }
    }

    ffRafId = requestAnimationFrame(step);
  }

  if (topDownloadBtn) {
    topDownloadBtn.addEventListener("click", fastForwardToDownload);
  }

  function scrollToTopSmooth(e) {
    if (e) e.preventDefault();
    cancelFastForward();
    window.scrollTo({ top: 0, behavior: reducedMotion ? "auto" : "smooth" });
  }

  if (replayBtn) replayBtn.addEventListener("click", scrollToTopSmooth);
  if (brandTopLink) brandTopLink.addEventListener("click", scrollToTopSmooth);
})();
