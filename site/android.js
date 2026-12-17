// The Android beta waitlist (android.html). Two calls to Supabase, both RPCs in
// supabase/migrations/20261217100000_android_waitlist.sql; nothing else leaves the page.
(function () {
  "use strict";
  var API = "https://lyjpasohztmhrnvsmomr.supabase.co/rest/v1/rpc/";
  // The publishable key, the same one as account-link.js and the app.
  var KEY = "sb_publishable_QQ62tr1XKRyqETfkl9O4iA_JwHYQsK4";
  var EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

  function el(id) { return document.getElementById(id); }

  // Where the visitor came from, e.g. ?src=ig on the Instagram link (or utm_source).
  var source = null;
  try {
    var q = new URLSearchParams(location.search);
    var s = (q.get("src") || q.get("utm_source") || "").toLowerCase();
    if (/^[a-z0-9_-]{1,20}$/.test(s)) source = s;
  } catch (e) { /* old browser: no source */ }

  function rpc(name, body) {
    return fetch(API + name, {
      method: "POST",
      headers: { apikey: KEY, "Content-Type": "application/json" },
      body: JSON.stringify(body)
    }).then(function (res) {
      if (!res.ok) throw new Error("HTTP " + res.status);
      return res.json();
    });
  }

  function say(status, text, kind) {
    status.textContent = text;
    status.className = "status" + (kind ? " " + kind : "");
  }

  var OFFLINE = "The page couldn’t reach Snoutbook. Check your connection and try again.";

  var join = el("join"), joinGo = el("join-go"), joinStatus = el("join-status");
  join.addEventListener("submit", function (ev) {
    ev.preventDefault();
    var email = el("email").value.trim();
    if (!EMAIL.test(email)) { say(joinStatus, "That email doesn’t look right. Check it and try again.", "bad"); el("email").focus(); return; }
    if (!el("adult").checked || !el("consent").checked) { say(joinStatus, "Tick both boxes to join.", "bad"); return; }
    joinGo.disabled = true;
    say(joinStatus, "Adding you…");
    rpc("join_android_waitlist", {
      p_email: email, p_adult: true, p_consent: true, p_source: source, p_website: el("website").value
    }).then(function (r) {
      if (r === "joined") {
        join.reset();
        say(joinStatus, "You’re on the list. When the beta opens, Google Play will send an invite to " + email + ".", "good");
      } else if (r === "already") {
        say(joinStatus, "You’re already on the list.", "good");
      } else if (r === "busy") {
        say(joinStatus, "We can’t take more sign-ups right now. Please try again later.", "bad");
      } else {
        say(joinStatus, "That didn’t work. Check the email and both boxes, then try again.", "bad");
      }
    }, function () { say(joinStatus, OFFLINE, "bad"); })
      .then(function () { joinGo.disabled = false; });
  });

  var leave = el("leave-form"), leaveGo = el("leave-go"), leaveStatus = el("leave-status");
  leave.addEventListener("submit", function (ev) {
    ev.preventDefault();
    var email = el("leave-email").value.trim();
    if (!EMAIL.test(email)) { say(leaveStatus, "That email doesn’t look right. Check it and try again.", "bad"); el("leave-email").focus(); return; }
    leaveGo.disabled = true;
    say(leaveStatus, "Removing…");
    rpc("leave_android_waitlist", { p_email: email, p_website: el("leave-website").value })
      .then(function (r) {
        if (r === "busy") say(leaveStatus, "Your network has made too many tries. Please try again in an hour.", "bad");
        else { leave.reset(); say(leaveStatus, "If that email was on the list, it isn’t any more.", "good"); }
      }, function () { say(leaveStatus, OFFLINE, "bad"); })
      .then(function () { leaveGo.disabled = false; });
  });
})();
