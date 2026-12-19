// The links in Snoutbook's account emails (supabase/templates,
// ADR-0050). The token comes in the URL fragment, so no server log sees it, and
// nothing is used up until the button is pressed (mail scanners open links).
(function () {
  "use strict";
  var API = "https://lyjpasohztmhrnvsmomr.supabase.co/auth/v1";
  // The publishable key, the same one that ships inside the app.
  var KEY = "sb_publishable_QQ62tr1XKRyqETfkl9O4iA_JwHYQsK4";

  var params = new URLSearchParams(location.hash.slice(1));
  var tokenHash = params.get("token_hash");
  var type = params.get("type");
  var TYPES = ["signup", "recovery", "magiclink", "invite", "email_change"];
  if (!tokenHash || TYPES.indexOf(type) < 0) return;
  history.replaceState(null, "", location.pathname);

  var el = function (id) { return document.getElementById(id); };
  var form = el("form"), button = el("go"), status = el("status"), password = el("password");
  var openApp = el("open-app"), openAppBtn = el("open-app-btn"), showWebForm = el("show-web-form");
  var change = type === "email_change";
  // A recovery, sign-in or invitation link ends with a new password.
  var reset = type !== "signup" && !change;
  var session = null;
  var isPhone = /iPhone|iPad|iPod|Android/i.test(navigator.userAgent || "");
  var canOpenApp = isPhone && (type === "signup" || type === "magiclink") && openApp && openAppBtn;
  // Typed twice: whatever is typed here becomes the password (see below), so a typo
  // must not lock the owner out.
  var again = el("again");

  el("title").textContent = reset ? "Choose a new password" : "Confirm your email";
  status.textContent = reset ? "" : "Type your password to finish creating your account.";
  button.textContent = reset ? "Set password" : "Confirm my email";
  // Confirming asks for the password too: the auth server keeps the one from
  // the first sign-up with an address, which need not be its owner's. What the
  // owner of the mailbox types here is the password from now on.
  el("password-label").textContent = reset ? "New password (at least 8 characters)" : "Your password";
  password.autocomplete = "new-password";
  if (change) {
    el("title").textContent = "Confirm your new email";
    status.textContent = "";
    button.textContent = "Confirm the change";
    el("password-label").hidden = true;
    password.hidden = true;
    password.required = false;
    password.disabled = true;
    el("again-row").hidden = true;
    again.required = false;
    again.disabled = true;
  }
  if (canOpenApp) {
    el("title").textContent = "Open Snoutbook";
    status.textContent = "Tap below to continue in the app. Nothing is used until the app opens.";
    openAppBtn.href = "com.snoutbook.app://login-callback#token_hash=" +
      encodeURIComponent(tokenHash) + "&type=" + encodeURIComponent(type);
    openApp.hidden = false;
    form.hidden = true;
    if (showWebForm) {
      showWebForm.addEventListener("click", function (event) {
        event.preventDefault();
        openApp.hidden = true;
        el("title").textContent = reset ? "Choose a new password" : "Confirm your email";
        status.textContent = reset ? "" : "Type your password to finish creating your account.";
        form.hidden = false;
      });
    }
  } else {
    form.hidden = false;
  }

  function call(method, path, body, token) {
    var headers = { apikey: KEY, "Content-Type": "application/json" };
    if (token) headers.Authorization = "Bearer " + token;
    return fetch(API + path, { method: method, headers: headers, body: JSON.stringify(body) })
      .then(function (res) {
        return res.json().catch(function () { return {}; }).then(function (data) {
          if (!res.ok) throw data;
          return data;
        });
      });
  }

  function done(text) {
    form.hidden = true;
    status.textContent = text;
  }

  form.addEventListener("submit", function (event) {
    event.preventDefault();
    if (!change && again.value !== password.value) {
      status.textContent = "The two passwords don't match.";
      return;
    }
    button.disabled = true;
    if (change) {
      call("POST", "/verify", { type: type, token_hash: tokenHash })
        .then(function () {
          done("Confirmed. If your other address got a link too, open that one as well.");
        })
        .catch(failed);
      return;
    }
    var verified = session
      ? Promise.resolve(session)
      : call("POST", "/verify", { type: type, token_hash: tokenHash })
          .then(function (data) { session = data.access_token; return session; });
    verified
      .then(function (token) {
        return call("PUT", "/user", { password: password.value }, token).catch(function (error) {
          // Confirming with the password already on the account.
          if (reset || !error || error.error_code !== "same_password") throw error;
        });
      })
      .then(function () {
        done((type === "signup" ? "Email confirmed." : type === "recovery" ? "Password changed." : "Password set.") + " Go back to Snoutbook and sign in.");
      })
      .catch(failed);
  });

  function failed(error) {
    button.disabled = false;
    var code = error && error.error_code;
    if (code === "otp_expired") {
      done("This link has expired or was already used. Ask for a new one in the app.");
    } else if (code === "weak_password" || code === "same_password") {
      status.textContent = error.msg || "Choose a different password.";
    } else {
      status.textContent = "Sorry, that didn't work. Check your connection and try again.";
    }
  }
})();
