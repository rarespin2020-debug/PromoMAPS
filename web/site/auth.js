(function () {
  "use strict";

  var FIREBASE_API_KEY = "AIzaSyAgIFLCyxFgvFcGzpMHC0gcH-elbh7Wijk";
  var ID_TOOLKIT = "https://identitytoolkit.googleapis.com/v1/accounts:";
  var TOKEN_URL = "https://securetoken.googleapis.com/v1/token?key=" + encodeURIComponent(FIREBASE_API_KEY);
  var SESSION_KEY = "promomap_cloud_session_v1";
  var SIGNUP_LOG_KEY = "promomap_signup_timestamps_v1";
  var LOGIN_FAIL_KEY = "promomap_login_failures_v1";
  var OOB_COOLDOWN_KEY = "promomap_oob_last_sent_v1";

  function sanitizeDisplayName(raw) {
    return String(raw || "")
      .replace(/[\u0000-\u001F\u007F]/g, " ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, 80);
  }

  function checkOobCooldown() {
    try {
      var last = Number(localStorage.getItem(OOB_COOLDOWN_KEY) || "0");
      if (last && Date.now() - last < 60000) {
        var waitSec = Math.ceil((60000 - (Date.now() - last)) / 1000);
        return "Așteaptă " + waitSec + " secunde înainte de a trimite un nou e-mail.";
      }
    } catch (_) {}
    return null;
  }

  function recordOobSent() {
    try { localStorage.setItem(OOB_COOLDOWN_KEY, String(Date.now())); } catch (_) {}
  }

  var DISPOSABLE_DOMAINS = {
    "mailinator.com": 1, "guerrillamail.com": 1, "guerrillamailblock.com": 1,
    "tempmail.com": 1, "temp-mail.org": 1, "10minutemail.com": 1,
    "yopmail.com": 1, "trashmail.com": 1, "trashmail.de": 1,
    "sharklasers.com": 1, "throwawaymail.com": 1, "getnada.com": 1,
    "dispostable.com": 1, "maildrop.cc": 1, "fakeinbox.com": 1,
    "mohmal.com": 1, "emailondeck.com": 1, "mintemail.com": 1,
    "mailnesia.com": 1, "mytemp.email": 1, "tempmailo.com": 1,
    "burnermail.io": 1, "mailcatch.com": 1, "inboxbear.com": 1,
    "getairmail.com": 1, "crazymailing.com": 1, "grr.la": 1,
    "spam4.me": 1, "bccto.me": 1, "tempail.com": 1
  };

  var pendingVerifyIdToken = null;
  var currentChallenge = { prompt: "", answer: 0 };

  function byId(id) {
    return document.getElementById(id);
  }

  function showAlert(message, type) {
    var box = byId("auth-alert");
    if (!box) return;
    box.textContent = message;
    box.className = "auth-alert " + (type === "ok" ? "auth-alert-ok" : "auth-alert-err");
    box.hidden = false;
  }

  function clearAlert() {
    var box = byId("auth-alert");
    if (box) box.hidden = true;
  }

  function generateChallenge() {
    var ops = ["+", "-", "*"];
    var op = ops[Math.floor(Math.random() * ops.length)];
    var a, b, ans, sym;
    if (op === "+") {
      a = 6 + Math.floor(Math.random() * 14);
      b = 4 + Math.floor(Math.random() * 12);
      ans = a + b;
      sym = "+";
    } else if (op === "-") {
      a = 14 + Math.floor(Math.random() * 12);
      b = 3 + Math.floor(Math.random() * 10);
      ans = a - b;
      sym = "−";
    } else {
      a = 3 + Math.floor(Math.random() * 6);
      b = 2 + Math.floor(Math.random() * 6);
      ans = a * b;
      sym = "×";
    }
    currentChallenge = { prompt: "Verificare umană: Cât face " + a + " " + sym + " " + b + "?", answer: ans };
    var label = byId("challenge-label");
    if (label) label.textContent = currentChallenge.prompt;
    var input = byId("signup-challenge");
    if (input) input.value = "";
  }

  function checkPasswordRules(pw) {
    return {
      len: pw.length >= 10,
      upper: /[A-Z]/.test(pw),
      lower: /[a-z]/.test(pw),
      digit: /[0-9]/.test(pw),
      special: /[^A-Za-z0-9\s]/.test(pw)
    };
  }

  function updatePasswordChecklist(pw) {
    var rules = checkPasswordRules(pw);
    var list = byId("pw-rules");
    if (!list) return;
    Object.keys(rules).forEach(function (key) {
      var li = list.querySelector('[data-rule="' + key + '"]');
      if (li) li.classList.toggle("rule-ok", !!rules[key]);
    });
  }

  function isDisposableEmail(email) {
    var parts = email.toLowerCase().split("@");
    if (parts.length !== 2) return false;
    var domain = parts[1].trim();
    if (DISPOSABLE_DOMAINS[domain]) return true;
    var labels = domain.split(".");
    if (labels.length > 2) {
      var root = labels.slice(-2).join(".");
      if (DISPOSABLE_DOMAINS[root]) return true;
    }
    return false;
  }

  function checkSignupRateLimit() {
    var now = Date.now();
    var arr = [];
    try {
      arr = JSON.parse(localStorage.getItem(SIGNUP_LOG_KEY) || "[]");
    } catch (_) {}
    arr = arr.filter(function (ts) { return now - ts < 86400000; });
    if (arr.length > 0 && now - arr[arr.length - 1] < 60000) {
      var waitSec = Math.ceil((60000 - (now - arr[arr.length - 1])) / 1000);
      return "Te rugăm să aștepți " + waitSec + " secunde înainte de a crea un alt cont.";
    }
    if (arr.length >= 3) {
      return "Ai atins limita de 3 conturi noi în 24 de ore pe acest dispozitiv.";
    }
    return null;
  }

  function recordSignupAttempt() {
    var now = Date.now();
    var arr = [];
    try {
      arr = JSON.parse(localStorage.getItem(SIGNUP_LOG_KEY) || "[]");
    } catch (_) {}
    arr = arr.filter(function (ts) { return now - ts < 86400000; });
    arr.push(now);
    try { localStorage.setItem(SIGNUP_LOG_KEY, JSON.stringify(arr)); } catch (_) {}
  }

  function checkLoginLockout() {
    try {
      var state = JSON.parse(localStorage.getItem(LOGIN_FAIL_KEY) || "{}");
      if (state.lockedUntil && Date.now() < state.lockedUntil) {
        var waitSec = Math.ceil((state.lockedUntil - Date.now()) / 1000);
        return "Prea multe încercări greșite. Încearcă din nou în " + waitSec + " secunde.";
      }
    } catch (_) {}
    return null;
  }

  function recordLoginFailure() {
    var state = { count: 0, lockedUntil: 0 };
    try { state = JSON.parse(localStorage.getItem(LOGIN_FAIL_KEY) || '{"count":0,"lockedUntil":0}'); } catch (_) {}
    state.count = (state.count || 0) + 1;
    if (state.count >= 5) {
      state.lockedUntil = Date.now() + 60000;
      state.count = 0;
    }
    try { localStorage.setItem(LOGIN_FAIL_KEY, JSON.stringify(state)); } catch (_) {}
  }

  function clearLoginFailures() {
    try { localStorage.removeItem(LOGIN_FAIL_KEY); } catch (_) {}
  }

  async function firebaseCall(endpoint, body) {
    var res = await fetch(ID_TOOLKIT + endpoint + "?key=" + encodeURIComponent(FIREBASE_API_KEY), {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body)
    });
    var data = await res.json().catch(function () { return {}; });
    if (!res.ok) {
      var code = (data && data.error && data.error.message) ? String(data.error.message) : "AUTH_ERROR";
      throw new Error(code);
    }
    return data;
  }

  function mapFirebaseError(code) {
    var upper = String(code || "").toUpperCase();
    if (upper.indexOf("EMAIL_EXISTS") >= 0) return "Există deja un cont cu această adresă de e-mail. Folosește Conectare.";
    if (upper.indexOf("INVALID_LOGIN_CREDENTIALS") >= 0 || upper.indexOf("EMAIL_NOT_FOUND") >= 0 || upper.indexOf("INVALID_PASSWORD") >= 0) {
      return "E-mail sau parolă incorectă.";
    }
    if (upper.indexOf("TOO_MANY_ATTEMPTS_TRY_LATER") >= 0) {
      return "Prea multe încercări. Așteaptă puțin și încearcă din nou.";
    }
    if (upper.indexOf("USER_DISABLED") >= 0) return "Acest cont a fost dezactivat.";
    if (upper.indexOf("INVALID_EMAIL") >= 0) return "Adresa de e-mail nu este validă.";
    if (upper.indexOf("WEAK_PASSWORD") >= 0) return "Parola este prea slabă. Alege o parolă mai puternică.";
    return "Operațiunea nu a putut fi finalizată. Verifică conexiunea și încearcă din nou.";
  }

  function readSession() {
    try {
      var raw = localStorage.getItem(SESSION_KEY);
      return raw ? JSON.parse(raw) : null;
    } catch (_) {
      return null;
    }
  }

  function writeSession(session) {
    try {
      if (!session) localStorage.removeItem(SESSION_KEY);
      else localStorage.setItem(SESSION_KEY, JSON.stringify(session));
    } catch (_) {}
  }

  async function ensureFreshToken(session) {
    if (!session || !session.refreshToken) return null;
    if (session.expiresAt && Date.now() < session.expiresAt - 60000) {
      return session.idToken;
    }
    var res = await fetch(TOKEN_URL, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: "grant_type=refresh_token&refresh_token=" + encodeURIComponent(session.refreshToken)
    });
    if (!res.ok) {
      writeSession(null);
      return null;
    }
    var data = await res.json();
    session.idToken = data.id_token;
    session.refreshToken = data.refresh_token || session.refreshToken;
    session.expiresAt = Date.now() + Number(data.expires_in || 3600) * 1000;
    writeSession(session);
    return session.idToken;
  }

  function renderView() {
    var session = readSession();
    var outBox = byId("auth-signed-out");
    var inBox = byId("auth-signed-in");
    if (!outBox || !inBox) return;
    if (session && session.email && session.emailVerified) {
      outBox.hidden = true;
      inBox.hidden = false;
      byId("profile-name").textContent = session.displayName || session.email;
      byId("profile-email").textContent = session.email;
      byId("profile-display-name").value = session.displayName || "";
    } else {
      outBox.hidden = false;
      inBox.hidden = true;
    }
  }

  function setTab(mode) {
    var isSignup = mode === "signup";
    byId("tab-signin").classList.toggle("active", !isSignup);
    byId("tab-signin").setAttribute("aria-selected", !isSignup ? "true" : "false");
    byId("tab-signup").classList.toggle("active", isSignup);
    byId("tab-signup").setAttribute("aria-selected", isSignup ? "true" : "false");
    byId("signin-form").hidden = isSignup;
    byId("signup-form").hidden = !isSignup;
    clearAlert();
    if (isSignup) generateChallenge();
  }

  document.addEventListener("DOMContentLoaded", function () {
    if (!byId("auth-signed-out")) return;

    generateChallenge();
    renderView();

    byId("tab-signin").addEventListener("click", function () { setTab("signin"); });
    byId("tab-signup").addEventListener("click", function () { setTab("signup"); });
    byId("challenge-refresh").addEventListener("click", generateChallenge);

    document.querySelectorAll("[data-toggle-pw]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        var input = byId(btn.getAttribute("data-toggle-pw"));
        if (!input) return;
        var showing = input.type === "text";
        input.type = showing ? "password" : "text";
        btn.textContent = showing ? "Arată" : "Ascunde";
      });
    });

    byId("signup-password").addEventListener("input", function (e) {
      updatePasswordChecklist(e.target.value);
    });

    byId("signup-form").addEventListener("submit", async function (e) {
      e.preventDefault();
      clearAlert();

      var limitErr = checkSignupRateLimit();
      if (limitErr) {
        showAlert(limitErr, "err");
        return;
      }

      var name = sanitizeDisplayName(byId("signup-name").value);
      var email = byId("signup-email").value.trim().toLowerCase();
      var pw = byId("signup-password").value;
      var confirmPw = byId("signup-confirm").value;
      var challengeAns = byId("signup-challenge").value.trim();
      var agreed = byId("signup-terms").checked;

      if (name.length < 2) {
        showAlert("Introdu numele tău complet (minim 2 caractere).", "err");
        return;
      }
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
        showAlert("Introdu o adresă de e-mail validă.", "err");
        return;
      }
      if (isDisposableEmail(email)) {
        showAlert("Adresele de e-mail temporare nu sunt permise. Folosește adresa ta reală.", "err");
        return;
      }
      var rules = checkPasswordRules(pw);
      if (!rules.len || !rules.upper || !rules.lower || !rules.digit || !rules.special) {
        showAlert("Parola trebuie să aibă minim 10 caractere, literă mare, literă mică, cifră și simbol.", "err");
        return;
      }
      if (pw !== confirmPw) {
        showAlert("Parolele introduse nu coincid.", "err");
        return;
      }
      if (Number(challengeAns) !== currentChallenge.answer || !/^-?\d+$/.test(challengeAns)) {
        showAlert("Răspunsul la verificarea umană este greșit. Încearcă noua întrebare.", "err");
        generateChallenge();
        return;
      }
      if (!agreed) {
        showAlert("Confirmă acordul cu Termenii și Politica de confidențialitate.", "err");
        return;
      }

      var btn = byId("signup-submit");
      btn.disabled = true;
      btn.textContent = "Se creează contul…";
      try {
        var created = await firebaseCall("signUp", {
          email: email,
          password: pw,
          returnSecureToken: true
        });
        await firebaseCall("update", {
          idToken: created.idToken,
          displayName: name,
          returnSecureToken: false
        });
        await firebaseCall("sendOobCode", {
          requestType: "VERIFY_EMAIL",
          idToken: created.idToken
        });
        recordSignupAttempt();
        pendingVerifyIdToken = created.idToken;
        byId("signup-form").reset();
        updatePasswordChecklist("");
        setTab("signin");
        byId("signin-email").value = email;
        byId("resend-verify-box").hidden = false;
        showAlert(
          "Cont creat! Am trimis un link de confirmare la " + email + ". Apasă linkul din e-mail (verifică și Spam), apoi conectează-te.",
          "ok"
        );
      } catch (err) {
        showAlert(mapFirebaseError(err.message), "err");
        generateChallenge();
      } finally {
        btn.disabled = false;
        btn.textContent = "Creează cont și trimite e-mail de verificare";
      }
    });

    byId("signin-form").addEventListener("submit", async function (e) {
      e.preventDefault();
      clearAlert();

      var lockErr = checkLoginLockout();
      if (lockErr) {
        showAlert(lockErr, "err");
        return;
      }

      var email = byId("signin-email").value.trim().toLowerCase();
      var pw = byId("signin-password").value;
      if (!email || !pw) {
        showAlert("Introdu adresa de e-mail și parola.", "err");
        return;
      }

      var btn = byId("signin-submit");
      btn.disabled = true;
      btn.textContent = "Se verifică…";
      try {
        var signedIn = await firebaseCall("signInWithPassword", {
          email: email,
          password: pw,
          returnSecureToken: true
        });
        var lookup = await firebaseCall("lookup", { idToken: signedIn.idToken });
        var userInfo = (lookup.users && lookup.users[0]) || {};
        if (!userInfo.emailVerified) {
          pendingVerifyIdToken = signedIn.idToken;
          byId("resend-verify-box").hidden = false;
          showAlert("Adresa de e-mail nu este încă verificată. Deschide linkul primit pe e-mail și încearcă din nou.", "err");
          return;
        }
        clearLoginFailures();
        pendingVerifyIdToken = null;
        byId("resend-verify-box").hidden = true;
        writeSession({
          id: signedIn.localId,
          email: signedIn.email,
          displayName: userInfo.displayName || signedIn.displayName || null,
          emailVerified: true,
          idToken: signedIn.idToken,
          refreshToken: signedIn.refreshToken,
          expiresAt: Date.now() + Number(signedIn.expiresIn || 3600) * 1000
        });
        byId("signin-password").value = "";
        renderView();
        showAlert("Te-ai conectat cu succes!", "ok");
      } catch (err) {
        recordLoginFailure();
        showAlert(mapFirebaseError(err.message), "err");
      } finally {
        btn.disabled = false;
        btn.textContent = "Conectare în cont";
      }
    });

    byId("resend-verify-btn").addEventListener("click", async function () {
      if (!pendingVerifyIdToken) {
        showAlert("Încearcă mai întâi să te conectezi pentru a putea retrimite e-mailul de verificare.", "err");
        return;
      }
      var oobErr = checkOobCooldown();
      if (oobErr) {
        showAlert(oobErr, "err");
        return;
      }
      var btn = byId("resend-verify-btn");
      btn.disabled = true;
      try {
        await firebaseCall("sendOobCode", {
          requestType: "VERIFY_EMAIL",
          idToken: pendingVerifyIdToken
        });
        recordOobSent();
        showAlert("Am retrimis e-mailul de verificare. Verifică Inbox și Spam.", "ok");
      } catch (err) {
        showAlert(mapFirebaseError(err.message), "err");
      } finally {
        btn.disabled = false;
      }
    });

    byId("forgot-password-btn").addEventListener("click", async function () {
      var email = byId("signin-email").value.trim().toLowerCase();
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
        showAlert("Scrie adresa ta de e-mail în câmpul de sus, apoi apasă «Ai uitat parola?».", "err");
        return;
      }
      var oobErr = checkOobCooldown();
      if (oobErr) {
        showAlert(oobErr, "err");
        return;
      }
      var btn = byId("forgot-password-btn");
      btn.disabled = true;
      try {
        await firebaseCall("sendOobCode", {
          requestType: "PASSWORD_RESET",
          email: email
        });
        recordOobSent();
        showAlert("Dacă există un cont cu adresa " + email + ", ai primit un link de resetare a parolei.", "ok");
      } catch (err) {
        showAlert(mapFirebaseError(err.message), "err");
      } finally {
        btn.disabled = false;
      }
    });

    byId("profile-form").addEventListener("submit", async function (e) {
      e.preventDefault();
      var session = readSession();
      var nextName = sanitizeDisplayName(byId("profile-display-name").value);
      if (!session || nextName.length < 2) {
        showAlert("Numele trebuie să aibă minim 2 caractere.", "err");
        return;
      }
      var btn = byId("profile-save-btn");
      btn.disabled = true;
      try {
        var token = await ensureFreshToken(session);
        if (!token) throw new Error("TOKEN_EXPIRED");
        await firebaseCall("update", {
          idToken: token,
          displayName: nextName,
          returnSecureToken: false
        });
        session.displayName = nextName;
        writeSession(session);
        renderView();
        showAlert("Numele profilului a fost actualizat.", "ok");
      } catch (err) {
        showAlert(mapFirebaseError(err.message), "err");
      } finally {
        btn.disabled = false;
      }
    });

    byId("signout-btn").addEventListener("click", function () {
      pendingVerifyIdToken = null;
      writeSession(null);
      renderView();
      showAlert("Te-ai deconectat.", "ok");
    });

    byId("delete-account-btn").addEventListener("click", async function () {
      if (!window.confirm("Sigur vrei să ștergi definitiv contul tău PromoMAPS? Această acțiune nu poate fi anulată.")) {
        return;
      }
      var session = readSession();
      if (!session) return;
      var btn = byId("delete-account-btn");
      btn.disabled = true;
      try {
        var token = await ensureFreshToken(session);
        if (!token) throw new Error("TOKEN_EXPIRED");
        await firebaseCall("delete", { idToken: token });
        pendingVerifyIdToken = null;
        writeSession(null);
        renderView();
        showAlert("Contul tău a fost șters definitiv.", "ok");
      } catch (err) {
        showAlert(mapFirebaseError(err.message), "err");
      } finally {
        btn.disabled = false;
      }
    });
  });
})();
