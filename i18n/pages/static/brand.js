/* /brand — copy buttons, TOC active highlight, lockup ground preview, and
 * mobile jump auto-close, as progressive enhancement only.
 *
 * the page is fully usable with this file blocked or absent: every copyable
 * value is visible, selectable text, every asset has a real <a download>, and
 * every section link is a real anchor. zero third-party code, zero network calls.
 */
(function () {
  'use strict';

  document.documentElement.classList.add('js');

  var live = document.getElementById('copy-live');
  var labels = (live && live.dataset) || {};
  var SUCCESS = labels.copied || '[[i18n:site.brandscript.copied]]';
  var FALLBACK = labels.fallback || '[[i18n:site.brandscript.selectandcopy]]';
  var COPY_FAILED = labels.copyFailed || '[[i18n:site.brandscript.copyfailed]]';
  var HOLD_MS = 1500;

  function announce(msg) { if (live) { live.textContent = ''; live.textContent = msg; } }

  function resolveText(btn) {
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
        var clone = src.cloneNode(true);
        clone.querySelectorAll(skip).forEach(function (n) { n.remove(); });
        return clone.textContent;
      }
      return src.textContent;
    }
    return null;
  }

  function selectSource(btn) {
    var sel = btn.getAttribute('data-copy-from');
    if (!sel) return;
    var src = document.querySelector(sel);
    if (!src || !src.offsetParent) return;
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
    var isChip = btn.classList.contains('chip');
    var tag = isChip ? btn.querySelector('.copy-tag') : null;
    if (tag) {
      if (tag._orig == null) { tag._orig = tag.textContent; }
      tag.textContent = label;
    } else if (!isChip) {
      if (btn._orig == null) { btn._orig = btn.textContent; }
      btn.textContent = label;
    }
    if (state) { btn.setAttribute('data-state', state); }
    if (isChip && state === 'done') { btn.setAttribute('data-copied', label); }
    btn._t = setTimeout(function () {
      if (tag) { tag.textContent = tag._orig; }
      else if (!isChip) { btn.textContent = btn._orig; }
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

  document.querySelectorAll('.copy-btn, .swatch .chip').forEach(function (btn) {
    btn.addEventListener('click', function () { onCopy(btn); });
  });

  // Lockup ground preview toggle (on cream / on ink).
  document.querySelectorAll('[data-stage-toggle]').forEach(function (group) {
    var targetId = group.getAttribute('data-stage-toggle');
    var stage = targetId && document.getElementById(targetId);
    if (!stage) return;
    var btns = group.querySelectorAll('button[data-ground]');
    btns.forEach(function (btn) {
      btn.addEventListener('click', function () {
        var ground = btn.getAttribute('data-ground');
        stage.classList.remove('cream', 'dark');
        stage.classList.add(ground === 'dark' ? 'dark' : 'cream');
        btns.forEach(function (b) {
          b.setAttribute('aria-pressed', b === btn ? 'true' : 'false');
        });
      });
    });
  });

  // Mobile jump disclosure closes cleanly when a section link is selected.
  var jump = document.querySelector('details.brand-jump');
  if (jump) {
    jump.querySelectorAll('a[href^="#"]').forEach(function (a) {
      a.addEventListener('click', function () { jump.open = false; });
    });
  }

  // Desktop sticky TOC active-section highlight.
  var tocLinks = Array.prototype.slice.call(
    document.querySelectorAll('.brand-toc a[href^="#"]')
  );
  if (tocLinks.length && typeof IntersectionObserver === 'function') {
    var linkById = {};
    var sections = [];
    tocLinks.forEach(function (a) {
      var id = a.getAttribute('href').slice(1);
      var sec = document.getElementById(id);
      if (sec) {
        linkById[id] = a;
        sections.push(sec);
      }
    });
    var setActive = function (id) {
      tocLinks.forEach(function (a) {
        if (a === linkById[id]) a.setAttribute('aria-current', 'true');
        else a.removeAttribute('aria-current');
      });
    };
    if (sections.length) setActive(sections[0].id);

    var visible = new Set();
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting) visible.add(e.target.id);
        else visible.delete(e.target.id);
      });
      for (var i = 0; i < sections.length; i++) {
        if (visible.has(sections[i].id)) {
          setActive(sections[i].id);
          return;
        }
      }
    }, { rootMargin: '-12% 0px -70% 0px', threshold: 0 });
    sections.forEach(function (sec) { observer.observe(sec); });
  }
})();
