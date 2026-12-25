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
  };
  function saveView() {
    var url = new URL(location.href);
    if (state.category === 'all') url.searchParams.delete('collection');
    else url.searchParams.set('collection', state.category);
    if (state.shown === PAGE_SIZE) url.searchParams.delete('shown');
    else url.searchParams.set('shown', state.shown);
    if (url.href !== location.href) history.pushState(null, '', url);
    applyFilterAndPaging();
  }

  function restoreView() {
    var params = new URLSearchParams(location.search);
    var tab = tabs.find(t => t.dataset.cat === params.get('collection'));
    state.category = tab ? tab.dataset.cat : 'all';
    state.shown = Math.min(cards.length, Math.max(PAGE_SIZE, parseInt(params.get('shown'), 10) || PAGE_SIZE));
    applyFilterAndPaging();
  }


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
      t.setAttribute('aria-pressed', String(t.dataset.cat === state.category));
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

    var heading = list.length > 1 ? L.promptMulti : L.promptSingle;

    var switcher = list.length > 1
      ? '<div class="gal-prompt-switcher" role="group">' +
          list.map(function (p, i) {
            return '<button type="button" class="gal-prompt-sw-btn" aria-pressed="' +
              (i === idx) + '" data-prompt-tab="' + id + ':' + i + '">' + esc(p.label) + '</button>';
          }).join('') +
        '</div>'
      : '';

    var tray = mount.querySelector('.gal-prompt-tray');
    if (tray) {
      var toggle = tray.querySelector('[data-toggle-prompt]');
      toggle.setAttribute('aria-expanded', String(isOpen));
      toggle.textContent = isOpen ? L.collapse : L.expand;
      var copy = tray.querySelector('[data-copy-prompt]');
      var preview = tray.querySelector('.gal-prompt-preview');
      if (copy.dataset.copyPrompt !== copyKey) {
        preview.textContent = cur.text;
        copy.dataset.copyPrompt = copyKey;
        copy.textContent = L.copy;
        copy.classList.remove('is-copied');
        tray.querySelector('.gal-manual').textContent = '';
      }
      preview.classList.toggle('is-open', isOpen);
      preview.tabIndex = isOpen ? 0 : -1;
      tray.querySelectorAll('[data-prompt-tab]').forEach((b, i) => b.setAttribute('aria-pressed', String(i === idx)));
      return;
    }
    mount.innerHTML =
      '<div class="gal-prompt-tray">' +
        '<div class="gal-prompt-head">' +
          '<span class="gal-prompt-label">' + esc(heading) + '</span>' +
          '<div class="gal-prompt-controls">' +
            '<button type="button" class="gal-mini-btn" data-copy-prompt="' + copyKey + '">' +
              esc(L.copy) +
            '</button>' +
            '<button type="button" class="gal-mini-btn" aria-expanded="' + isOpen + '" data-toggle-prompt="' + id + '">' +
              esc(isOpen ? L.collapse : L.expand) +
            '</button>' +
          '</div>' +
        '</div>' +
        switcher +
        '<div class="gal-manual" role="status"></div>' +
        '<div class="gal-prompt-box"><div class="gal-prompt-preview' + (isOpen ? ' is-open' : '') + '">' +
          esc(cur.text) +
        '</div></div>' +
      '</div>';
  }

  async function copyPrompt(btn) {
    var key = btn.dataset.copyPrompt;
    var [id, idx] = key.split(':');
    var text = state.prompts[id][idx].text;
    var card = btn.closest('.gal-card');
    var status = card.querySelector('.gal-manual');
    status.textContent = '';
    btn.classList.remove('is-copied');
    btn.textContent = L.copy;
    clearTimeout(btn.copyTimer);
    var copied = false;
    try {
      await navigator.clipboard.writeText(text);
      copied = true;
    } catch {
      if (btn.dataset.copyPrompt !== key) return;
      var ta = document.createElement('textarea');
      var focus = document.activeElement;
      try {
        ta.value = text;
        ta.style.cssText = 'position:fixed;opacity:0';
        document.body.appendChild(ta);
        ta.select();
        copied = document.execCommand('copy');
      } catch {
        copied = false;
      } finally {
        ta.remove();
        focus.focus({ preventScroll: true });
      }
    }
    if (btn.dataset.copyPrompt !== key) return;
    if (!copied) {
      state.expanded[id] = true;
      renderPromptTray(card);
      status.textContent = root.dataset.lManual;
      var preview = card.querySelector('.gal-prompt-preview');
      if (document.activeElement === btn) {
        preview.focus();
        window.getSelection().selectAllChildren(preview);
      }
      return;
    }
    announce(L.copied);
    btn.textContent = L.copied;
    btn.classList.add('is-copied');
    btn.copyTimer = setTimeout(function () {
      btn.textContent = L.copy;
      btn.classList.remove('is-copied');
    }, 2000);
  }

  root.addEventListener('click', function (e) {
    var btn = e.target.closest('button');
    if (!btn) return;
    if (btn.dataset.cat) {
      state.category = btn.dataset.cat;
      saveView();
      return;
    }
    if (btn === loadMoreBtn || btn === showAllBtn) {
      var first = cards[state.shown];
      state.shown = btn === showAllBtn ? cards.length : Math.min(cards.length, state.shown + PAGE_SIZE);
      saveView();
      if (first) first.querySelector('a[href]').focus();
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
      copyPrompt(btn);
    }
  });

  window.addEventListener('popstate', restoreView);
  restoreView();

  fetch('/gallery/prompts.json')
    .then(function (r) { return r.json(); })
    .then(function (data) {
      state.prompts = data || {};
      cards.forEach(renderPromptTray);
    })
    .catch(function () {});
})();
