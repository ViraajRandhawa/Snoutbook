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
  var change = type === "email_change";
  // A recovery, sign-in or invitation link ends with a new password.
  var reset = type !== "signup" && !change;
  var session = null, email = null;
  // Confirming an email: a typo here must not quietly become the password. The
  // password typed is first tried against the account; only if it differs is it
  // asked for twice and then set.
  var again = el("again"), twice = false;

  el("title").textContent = reset ? "Choose a new password" : "Confirm your email";
  status.textContent = reset ? "" : "Type your password to finish creating your account.";
  button.textContent = reset ? "Set password" : "Confirm my email";
  // Confirming asks for the password too: the auth server keeps the one from
  // the first sign-up with an address, which need not be its owner's. What the
  // owner of the mailbox types here (twice, if it differs) is the password from
  // now on.
  el("password-label").textContent = reset ? "New password (at least 8 characters)" : "Your password";
  password.autocomplete = reset ? "new-password" : "current-password";
  if (change) {
    el("title").textContent = "Confirm your new email";
    status.textContent = "";
    button.textContent = "Confirm the change";
    el("password-label").hidden = true;
    password.hidden = true;
    password.required = false;
    password.disabled = true;
  }
  form.hidden = false;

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
          .then(function (data) {
            session = data.access_token;
            email = data.user && data.user.email;
            return session;
          });
    verified
      .then(function (token) {
        if (reset || twice) {
          if (twice && again.value !== password.value) throw { error_code: "mismatch" };
          return call("PUT", "/user", { password: password.value }, token);
        }
        if (!email) throw { error_code: "ask_twice" };
        return call("POST", "/token?grant_type=password", { email: email, password: password.value })
          .catch(function (error) {
            if (!error || error.error_code !== "invalid_credentials") throw error;
            throw { error_code: "ask_twice" };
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
    if (code === "ask_twice") {
      // Not the password the account has: the mailbox's owner may make it theirs.
      twice = true;
      el("again-row").hidden = false;
      again.disabled = false;
      again.required = true;
      el("password-label").textContent = "Your password (at least 8 characters)";
      password.autocomplete = "new-password";
      button.textContent = "Set password and confirm";
      status.textContent = "That isn't the password this account was made with. Type it again below to make it your password from now on.";
      again.focus();
    } else if (code === "mismatch") {
      status.textContent = "The two passwords don't match.";
    } else if (code === "otp_expired") {
      done("This link has expired or was already used. Ask for a new one in the app.");
    } else if (code === "weak_password" || code === "same_password") {
      status.textContent = error.msg || "Choose a different password.";
    } else {
      status.textContent = "Sorry, that didn't work. Check your connection and try again.";
    }
  }
})();
