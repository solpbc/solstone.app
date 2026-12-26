import { scriptText } from '../../../i18n/account.mjs';

export function clearSupportDraftJs() {
  return `try {
    sessionStorage.removeItem('solstone-support-draft-v1');
    sessionStorage.removeItem('solstone-support-draft-v2');
    sessionStorage.removeItem('solstone-support-report');
  } catch (_) {}`;
}

// Only a random return reference travels through sign-in. Report text stays in this tab.
export function supportDraftJs(handoff = null) {
  const reference = /^[A-Za-z0-9_-]{43}$/.test(handoff) ? handoff : '';
  return String.raw`(function () {
  var key = 'solstone-support-draft-v2';
  var pending = 'solstone-support-report';
  var form = document.querySelector('form[action="/support"][data-support-form],form[action^="/support?"][data-support-form]');
  var tag = form && form.elements.draft_session.value;
  var params = new URLSearchParams(window.location.hash.slice(1));
  var report = params.get('report') === 'v1';
  var query = new URLSearchParams(window.location.search);
  var reference = query.get('handoff');
  if (report || reference) {
    query.delete('handoff');
    history.replaceState(null, '', window.location.pathname + (query.size ? '?' + query : ''));
  }
  function read(name) {
    try { return JSON.parse(sessionStorage.getItem(name)); } catch (_) { return null; }
  }
  function remove(name) {
    try { sessionStorage.removeItem(name); } catch (_) {}
  }
  function save(name, value) {
    try { sessionStorage.setItem(name, JSON.stringify(value)); return true; } catch (_) { return false; }
  }
  remove('solstone-support-draft-v1');
  var created = document.querySelector('[data-support-created]');
  var draft = read(key);
  if (!tag || created || !draft || draft.tag !== tag) {
    remove(key);
    draft = null;
  }
  var incoming = read(pending);
  if (tag || report || created || !'${reference}' || !incoming || incoming.id !== '${reference}' || incoming.until <= Date.now()) remove(pending);
  if (tag && !created && incoming && reference && reference === incoming.id && incoming.until > Date.now()) {
    draft = incoming.values;
  }
  if (report && !created) {
    var app = (params.get('app') || '').slice(0, 120);
    var lines = [];
    [
      ['app', 120, ${scriptText('account.supportdraft.fieldapp', "'")}],
      ['version', 120, ${scriptText('account.supportdraft.fieldversion', "'")}],
      ['build', 120, ${scriptText('account.supportdraft.fieldbuild', "'")}],
      ['os', 120, ${scriptText('account.supportdraft.fieldos', "'")}],
      ['os_version', 120, ${scriptText('account.supportdraft.fieldosversion', "'")}],
      ['route', 500, ${scriptText('account.supportdraft.fieldroute', "'")}],
      ['error_code', 200, ${scriptText('account.supportdraft.fielderrorcode', "'")}],
      ['state', 500, ${scriptText('account.supportdraft.fieldstate', "'")}],
    ].forEach(function (field) {
      var value = (params.get(field[0]) || '').slice(0, field[1]);
      if (value) lines.push(field[2] + ': ' + value);
    });
    var recent = (params.get('recent') || '').slice(0, 4000);
    if (recent) lines.push('', ${scriptText('account.supportdraft.recenterrorstatelines2', "'")}, recent);
    draft = { product: 'solstone', subject: app ? ${scriptText('account.supportdraft.reportfrom2', "'")} + app : '', description: lines.join('\n'), about: params.get('about') || '' };
    if (!form && (!'${reference}' || !save(pending, { id: '${reference}', until: Date.now() + 900000, values: draft }))) {
      var warning = document.createElement('p');
      warning.className = 'error';
      warning.textContent = ${scriptText('account.supportdraft.yourbrowsercouldntsavethisreportforsignincopyi', '"')};
      var text = document.createElement('pre');
      text.textContent = [draft.subject, draft.description, draft.about].filter(Boolean).join('\n\n');
      document.querySelector('main').append(warning, text);
      // A restored sign-in page must never replay the report, even with storage blocked.
      function forgetReport() { text.textContent = ''; text.remove(); warning.remove(); }
      window.addEventListener('pagehide', forgetReport);
      window.addEventListener('pageshow', function (event) { if (event.persisted) forgetReport(); });
    }
  }
  if (!form || !tag) return;
  var names = ['product', 'subject', 'description', 'about'];
  var stored = false;
  function persist() {
    var values = { tag: tag };
    names.forEach(function (name) { values[name] = form.elements[name].value; });
    stored = save(key, values);
  }
  if (!form.hasAttribute('data-support-returned') && draft) {
    names.forEach(function (name) {
      if (typeof draft[name] === 'string') form.elements[name].value = draft[name];
    });
  }
  if (!created && (draft || form.hasAttribute('data-support-returned'))) persist();
  form.addEventListener('input', persist);
  form.addEventListener('submit', persist);
  // Revalidate when coming back from another tab or the browser's history cache.
  var generation = 0;
  var retry;
  async function refresh() {
    var check = ++generation;
    document.body.hidden = true;
    var controller = new AbortController();
    var timer = setTimeout(function () { controller.abort(); }, 8000);
    try {
      var response = await fetch('/support?check=draft', {cache: 'no-store', redirect: 'manual', signal: controller.signal});
      if (check !== generation) return;
      var current = response.headers.get('X-Draft-Session');
      if (response.status === 401 || (response.status === 204 && current && current !== tag)) {
        var saved = read(key);
        if (saved && saved.tag === tag) remove(key);
        window.location.replace(window.location.pathname + window.location.search);
        return;
      }
      if (response.status !== 204 || current !== tag) throw Error();
      document.querySelector('main').hidden = false;
      if (retry) retry.hidden = true;
      if (!document.hidden) document.body.hidden = false;
    } catch (_) {
      if (check !== generation) return;
      // No answer about the session. Keep the draft, with the old page concealed.
      document.querySelector('main').hidden = true;
      if (!retry) {
        retry = document.createElement('section');
        retry.className = 'card';
        var message = document.createElement('p');
        message.textContent = ${scriptText('account.support.wecouldntloadyoursupportright', "'")};
        var button = document.createElement('button');
        button.className = 'btn primary';
        button.textContent = ${scriptText('account.support.tryagain', "'")};
        button.addEventListener('click', refresh);
        retry.append(message, button);
        document.body.append(retry);
      }
      retry.hidden = false;
      if (!document.hidden) document.body.hidden = false;
    } finally { clearTimeout(timer); }
  }
  window.addEventListener('pagehide', function () { document.body.hidden = true; });
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) return;
    // A successful submission in the next history entry cleared this draft.
    // Never re-enable a stale form or its old operation key on Back.
    if (stored) {
      try {
        if (!sessionStorage.getItem(key)) {
          window.location.replace(window.location.pathname + window.location.search);
          return;
        }
      } catch (_) { /* storage unavailable, ask the server about the session */ }
    }
    refresh();
  });
  document.addEventListener('visibilitychange', function () {
    if (document.hidden) document.body.hidden = true;
    else refresh();
  });
})();`;
}
