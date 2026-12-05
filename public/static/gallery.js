(function () {
  'use strict';

  var PAGE_SIZE = 6;
  var root = document.getElementById('gal-root');
  if (!root) return;

  var L = {
    showing: root.dataset.lShowing || 'showing',
    of: root.dataset.lOf || 'of',
    pieces: root.dataset.lPieces || 'pieces',
    show: root.dataset.lShow || 'show',
    more: root.dataset.lMore || 'more',
    showAll: root.dataset.lShowAll || 'show all',
    promptSingle: root.dataset.lPromptSingle || 'raw prompt as run',
    promptMulti: root.dataset.lPromptMulti || 'raw prompts as run',
    copy: root.dataset.lCopy || 'copy prompt',
    copied: root.dataset.lCopied || 'copied',
    expand: root.dataset.lExpand || 'read full prompt',
    collapse: root.dataset.lCollapse || 'hide full prompt',
  };

  var cards = Array.prototype.slice.call(root.querySelectorAll('.gal-card'));
  var tabs = Array.prototype.slice.call(root.querySelectorAll('.gal-tab'));
  var countEl = document.getElementById('gal-count');
  var pagerEl = document.getElementById('gal-pager');
  var pagerStatusEl = document.getElementById('gal-pager-status');
  var loadMoreBtn = document.getElementById('gal-load-more');
  var showAllBtn = document.getElementById('gal-show-all');
  var liveEl = document.getElementById('gal-live');

  var state = {
    category: 'all',
    shown: PAGE_SIZE,
    prompts: {},
    activeTab: {},
    expanded: {},
    copiedKey: null,
  };
  var copyTimer = null;

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function announce(msg) {
    if (liveEl) liveEl.textContent = msg;
  }

  function applyFilterAndPaging() {
    var matching = cards.filter(function (c) {
      return state.category === 'all' || c.dataset.category === state.category;
    });
    var isAll = state.category === 'all';
    var limit = isAll ? state.shown : matching.length;
    var visibleCount = Math.min(limit, matching.length);
    var shownSet = new Set(matching.slice(0, visibleCount));

    cards.forEach(function (c) {
      c.hidden = !shownSet.has(c);
    });

    tabs.forEach(function (t) {
      t.setAttribute('aria-selected', String(t.dataset.cat === state.category));
    });

    if (countEl) {
      countEl.textContent = isAll
        ? L.showing + ' ' + visibleCount + ' ' + L.of + ' ' + matching.length
        : matching.length + ' ' + L.pieces;
    }

    var remaining = matching.length - visibleCount;
    if (pagerEl) {
      pagerEl.hidden = !isAll || matching.length <= PAGE_SIZE;
    }
    if (pagerStatusEl) {
      pagerStatusEl.textContent = L.showing + ' ' + visibleCount + ' ' + L.of + ' ' + matching.length;
    }
    if (loadMoreBtn) {
      loadMoreBtn.hidden = remaining <= 0;
      if (remaining > 0) {
        var next = Math.min(PAGE_SIZE, remaining);
        loadMoreBtn.textContent = L.show + ' ' + next + ' ' + L.more;
      }
    }
    if (showAllBtn) {
      showAllBtn.hidden = remaining <= 0;
      if (remaining > 0) {
        showAllBtn.textContent = L.showAll + ' ' + matching.length;
      }
    }
  }

  function renderPromptTray(card) {
    var id = card.dataset.id;
    var list = state.prompts[id];
    var mount = card.querySelector('.gal-prompt-mount');
    if (!mount || !list || !list.length) return;

    var idx = Math.min(state.activeTab[id] || 0, list.length - 1);
    var cur = list[idx];
    var isOpen = Boolean(state.expanded[id]);
    var copyKey = id + ':' + idx;
    var isCopied = state.copiedKey === copyKey;
    var heading = list.length > 1 ? L.promptMulti : L.promptSingle;

    var switcher = list.length > 1
      ? '<div class="gal-prompt-switcher" role="tablist">' +
          list.map(function (p, i) {
            return '<button type="button" class="gal-prompt-sw-btn" role="tab" aria-selected="' +
              (i === idx) + '" data-prompt-tab="' + id + ':' + i + '">' + esc(p.label) + '</button>';
          }).join('') +
        '</div>'
      : '';

    mount.innerHTML =
      '<div class="gal-prompt-tray">' +
        '<div class="gal-prompt-head">' +
          '<span class="gal-prompt-label">' + esc(heading) + '</span>' +
          '<div class="gal-prompt-controls">' +
            '<button type="button" class="gal-mini-btn' + (isCopied ? ' is-copied' : '') + '" data-copy-prompt="' + copyKey + '">' +
              esc(isCopied ? L.copied : L.copy) +
            '</button>' +
            '<button type="button" class="gal-mini-btn" aria-expanded="' + isOpen + '" data-toggle-prompt="' + id + '">' +
              esc(isOpen ? L.collapse : L.expand) +
            '</button>' +
          '</div>' +
        '</div>' +
        switcher +
        '<div class="gal-prompt-box"><div class="gal-prompt-preview' + (isOpen ? ' is-open' : '') + '">' +
          esc(cur.text) +
        '</div></div>' +
      '</div>';
  }

  function copyPrompt(id, idx) {
    var list = state.prompts[id];
    if (!list || !list[idx]) return;
    var text = list[idx].text;
    var key = id + ':' + idx;
    var done = function () {
      state.copiedKey = key;
      announce(L.copied);
      var card = root.querySelector('.gal-card[data-id="' + id + '"]');
      if (card) renderPromptTray(card);
      clearTimeout(copyTimer);
      copyTimer = setTimeout(function () {
        if (state.copiedKey === key) {
          state.copiedKey = null;
          if (card) renderPromptTray(card);
        }
      }, 2000);
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done, function () { fallbackCopy(text, done); });
    } else {
      fallbackCopy(text, done);
    }
  }

  function fallbackCopy(text, cb) {
    try {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      ta.remove();
      cb();
    } catch (_) {}
  }

  root.addEventListener('click', function (e) {
    var btn = e.target.closest('button');
    if (!btn) return;
    if (btn.dataset.cat) {
      state.category = btn.dataset.cat;
      applyFilterAndPaging();
      return;
    }
    if (btn.id === 'gal-load-more') {
      state.shown = Math.min(cards.length, state.shown + PAGE_SIZE);
      applyFilterAndPaging();
      return;
    }
    if (btn.id === 'gal-show-all') {
      state.shown = cards.length;
      applyFilterAndPaging();
      return;
    }
    if (btn.dataset.togglePrompt) {
      var tid = btn.dataset.togglePrompt;
      state.expanded[tid] = !state.expanded[tid];
      var card = root.querySelector('.gal-card[data-id="' + tid + '"]');
      if (card) renderPromptTray(card);
      return;
    }
    if (btn.dataset.promptTab) {
      var parts = btn.dataset.promptTab.split(':');
      state.activeTab[parts[0]] = Number(parts[1]) || 0;
      var card2 = root.querySelector('.gal-card[data-id="' + parts[0] + '"]');
      if (card2) renderPromptTray(card2);
      return;
    }
    if (btn.dataset.copyPrompt) {
      var cp = btn.dataset.copyPrompt.split(':');
      copyPrompt(cp[0], Number(cp[1]) || 0);
    }
  });

  applyFilterAndPaging();

  fetch('/gallery/prompts.json')
    .then(function (r) { return r.json(); })
    .then(function (data) {
      state.prompts = data || {};
      cards.forEach(renderPromptTray);
    })
    .catch(function () {});
})();
