(function () {
  "use strict";

  var verEl = document.getElementById("latest-version");
  var notesEl = document.getElementById("update-notes");
  var badgeEl = document.getElementById("platform-badge");
  var androidMetaEl = document.getElementById("android-meta");

  var ua = (navigator.userAgent || "").toLowerCase();
  var isAndroid = ua.indexOf("android") !== -1;
  var isIOS = /iphone|ipad|ipod/.test(ua);

  if (badgeEl) {
    if (isAndroid) {
      badgeEl.textContent = "Dispozitiv Android detectat · Actualizare directă fără dezinstalare";
    } else if (isIOS) {
      badgeEl.textContent = "Android APK · Pentru iPhone folosește secțiunea iOS de mai jos";
    }
  }

  fetch("/catalog/config.json?t=" + Date.now(), { cache: "no-store" })
    .then(function (r) { return r.ok ? r.json() : null; })
    .then(function (cfg) {
      if (!cfg) return;
      if (cfg.latest_app_version && verEl) {
        verEl.textContent = "v" + cfg.latest_app_version;
      }
      if (cfg.update_message && notesEl) {
        notesEl.textContent = cfg.update_message;
      }
      if (cfg.latest_app_version && androidMetaEl) {
        var safeVersion = String(cfg.latest_app_version).replace(/[^0-9A-Za-z._+-]/g, "").slice(0, 32);
        androidMetaEl.replaceChildren();
        androidMetaEl.appendChild(document.createTextNode("Fișier: "));
        var strongEl = document.createElement("strong");
        strongEl.textContent = "PromoMAPS-android.apk";
        androidMetaEl.appendChild(strongEl);
        androidMetaEl.appendChild(
          document.createTextNode(" (v" + safeVersion + " · Semnat oficial)")
        );
      }
    })
    .catch(function () {});
})();
