import { scriptText } from '../../../i18n/account.mjs';

// Both forms that email a sign-in code. Continue waits for Turnstile, because the server sends
// nothing without its token. A press while the check is still running is held and submits once when
// it ends. The hold is dropped when the person goes back to the email field, so nothing submits
// behind them. A check that fails, can't load or takes too long submits without a token: the server
// then says no code was sent, with a fresh check to try again. The token is single-use, so a second
// press is stopped: it would fail the check and say no code was sent when one was.
//
// Turnstile calls the window functions by name (codeRequestForm in html.js).
export function codeRequestJs() {
  return `(function () {
  var widget = document.querySelector('.cf-turnstile');
  var form = widget.closest('form');
  var email = form.querySelector('input[name="email"]');
  var note = document.getElementById('check-note');
  var failed = false, asking = false, held = null, sent = false, rearm;

  function release() {
    clearTimeout(held);
    held = null;
    note.textContent = '';
  }
  function submitHeld() {
    if (held === null) return;
    release();
    if (form.requestSubmit) return form.requestSubmit();
    sent = true;
    form.submit();
  }
  function freshCheck() {
    clearTimeout(rearm);
    sent = false;
    if (!window.turnstile) return;
    failed = asking = false;
    window.turnstile.reset(widget);
  }

  window.codeCheckDone = function () {
    failed = asking = false;
    submitHeld();
  };
  window.codeCheckFailed = function () {
    failed = true;
    submitHeld();
  };
  window.codeCheckAsking = function () { asking = true; };

  form.addEventListener('submit', function (event) {
    var token = form.querySelector('[name="cf-turnstile-response"]');
    if (!sent && (failed || (token && token.value))) {
      release();
      sent = true;
      rearm = setTimeout(freshCheck, 12000);
      return;
    }
    event.preventDefault();
    if (sent || held !== null) return;
    note.textContent = ${scriptText('account.signin.waitingforcheck', '"')};
    held = setTimeout(function () { if (!asking) window.codeCheckFailed(); }, 15000);
  });
  ['input', 'pointerdown'].forEach(function (type) {
    email.addEventListener(type, release);
  });
  // Going back can restore this page with a spent token, or reload it. Safari then brings back
  // Turnstile's old frame, which stays blank until it is reset.
  window.addEventListener('pageshow', function (event) {
    if (event.persisted) {
      var old = document.getElementById('no-code');
      if (old) old.hidden = true;
      release();
    } else {
      var visit = performance.getEntriesByType('navigation')[0];
      if (sent || !visit || visit.type !== 'back_forward') return;
    }
    freshCheck();
  });
})();`;
}
