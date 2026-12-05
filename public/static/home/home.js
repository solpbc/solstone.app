/* solstone.app home page tab controller for the six agent-made pieces.
   Zero hardcoded prose: all labels and destinations come from the rendered HTML. */
(function () {
  var root = document.querySelector('[data-makes]');
  if (!root) { return; }
  var tabs = Array.prototype.slice.call(root.querySelectorAll('[role="tab"]'));
  var panels = Array.prototype.slice.call(root.querySelectorAll('[role="tabpanel"]'));
  var openLink = root.querySelector('[data-makes-open]');
  if (!tabs.length || !panels.length) { return; }

  function activate(index, focusTab) {
    var tab = tabs[index];
    if (!tab) { return; }
    var targetId = tab.getAttribute('aria-controls');
    tabs.forEach(function (t, i) {
      var on = i === index;
      t.setAttribute('aria-selected', on ? 'true' : 'false');
      t.setAttribute('tabindex', on ? '0' : '-1');
    });
    panels.forEach(function (p) {
      p.hidden = p.id !== targetId;
    });
    if (openLink) {
      var href = tab.getAttribute('data-open-href');
      var label = tab.getAttribute('data-open-label');
      if (href) { openLink.setAttribute('href', href); }
      if (label) { openLink.textContent = label; }
    }
    if (focusTab) { tab.focus(); }
  }

  tabs.forEach(function (tab, index) {
    tab.addEventListener('click', function () { activate(index, false); });
    tab.addEventListener('keydown', function (e) {
      var next = null;
      if (e.key === 'ArrowRight') { next = (index + 1) % tabs.length; }
      else if (e.key === 'ArrowLeft') { next = (index - 1 + tabs.length) % tabs.length; }
      else if (e.key === 'Home') { next = 0; }
      else if (e.key === 'End') { next = tabs.length - 1; }
      if (next !== null) {
        e.preventDefault();
        activate(next, true);
      }
    });
  });

  activate(0, false);
})();
