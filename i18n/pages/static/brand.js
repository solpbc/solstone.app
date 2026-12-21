/* /brand — copy buttons, as progressive enhancement only.
 *
 * the page is fully usable with this file blocked or absent: every copyable
 * value is visible, selectable text and every asset has a real <a download>.
 * this script adds copy-to-clipboard and nothing else: no third-party code
 * and no network calls (the Clipboard API is not a fetch).
 */
(function () {
  'use strict';

  // reveal copy buttons only once JS is confirmed running, so no-JS visitors
  // never see a dead control (they get selectable text + download links).
  document.documentElement.classList.add('js');

  var live = document.getElementById('copy-live');
  var labels = (live && live.dataset) || {};
  var SUCCESS = labels.copied || '[[i18n:site.brandscript.copied]]';
  var FALLBACK = labels.fallback || '[[i18n:site.brandscript.selectandcopy]]';
  var COPY_FAILED = labels.copyFailed || '[[i18n:site.brandscript.copyfailed]]';
  var HOLD_MS = 1500;

  function announce(msg) { if (live) { live.textContent = ''; live.textContent = msg; } }

  // text to copy for a given button, byte-exact where it matters.
  function resolveText(btn) {
    // the v̇ constant: build from explicit code points so editor/encoding
    // normalization can never corrupt it:
    // const VIT_MARK = '<U+0076><U+0307>';
    if (btn.hasAttribute('data-copy-text-const')) {
      return "const VIT_MARK = '" + String.fromCodePoint(0x76, 0x0307) + "';";
    }
    if (btn.hasAttribute('data-copy-text')) {
      return btn.getAttribute('data-copy-text');
    }
    var sel = btn.getAttribute('data-copy-from');
    if (sel) {
      var src = document.querySelector(sel);
      if (!src) return null;
      var skip = btn.getAttribute('data-skip');
      if (skip) {
        // copy the value without its little "kind" label
        var clone = src.cloneNode(true);
        clone.querySelectorAll(skip).forEach(function (n) { n.remove(); });
        return clone.textContent;
      }
      // textContent of an element holding e.g. v&#x307; is exactly the two
      // code points U+0076 U+0307 — byte-exact, single-sourced from the DOM.
      return src.textContent;
    }
    return null;
  }

  function selectSource(btn) {
    var sel = btn.getAttribute('data-copy-from');
    if (!sel) return;
    var src = document.querySelector(sel);
    if (!src || !src.offsetParent) return; // not selectable if not visible
    try {
      var range = document.createRange();
      range.selectNodeContents(src);
      var s = window.getSelection();
      s.removeAllRanges();
      s.addRange(range);
    } catch (e) { /* selection unsupported — value is still visible text */ }
  }

  function flash(btn, label, state) {
    if (btn._t) { clearTimeout(btn._t); }
    // swatch chips have no text label — confirm via data-state (CSS pill) +
    // the aria-live announcement only; don't write text into the color block.
    var isChip = btn.classList.contains('chip');
    if (!isChip) {
      if (btn._orig == null) { btn._orig = btn.textContent; }
      btn.textContent = label;
    }
    if (state) { btn.setAttribute('data-state', state); }
    if (isChip && state === 'done') { btn.setAttribute('data-copied', label); }
    btn._t = setTimeout(function () {
      if (!isChip) { btn.textContent = btn._orig; }
      btn.removeAttribute('data-state');
      if (isChip) { btn.removeAttribute('data-copied'); }
      btn._t = null;
    }, HOLD_MS);
  }

  function onCopy(btn) {
    var text = resolveText(btn);
    if (text == null) { return; }
    var ok = function () { flash(btn, SUCCESS, 'done'); announce(SUCCESS); };
    var fail = function () {
      selectSource(btn);
      flash(btn, FALLBACK, 'manual');
      announce(COPY_FAILED + ' ' + FALLBACK);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(ok, fail);
    } else {
      fail();
    }
  }

  // .copy-btn = labelled buttons (revealed only with JS). .swatch .chip =
  // the color block itself, always visible, click-to-copy its hex;
  // its no-JS path is the selectable hex text rendered beside it.
  document.querySelectorAll('.copy-btn, .swatch .chip').forEach(function (btn) {
    btn.addEventListener('click', function () { onCopy(btn); });
  });
})();
