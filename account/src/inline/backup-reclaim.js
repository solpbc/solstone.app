import { scriptText } from '../../../i18n/account.mjs';

// Getting back an encrypted backup kept after a sign-in was closed. The read-only access the
// portal returns becomes an rclone config file built here and downloaded straight away, so the
// storage credentials never appear on the page or in a command the owner pastes. The commands
// shown only name that file. The recovery key is never asked for here: restic asks for it on
// the owner's computer.

export function backupReclaimJs() {
  return `(function () {
  var errorEl = document.getElementById('reclaim-error');
  var againEl = document.getElementById('reclaim-again');
  var steps = document.getElementById('reclaim-steps');
  if (!steps) return;
  var MSG = {
    expired: ${scriptText('account.reclaim.errexpired', '"')},
    gone: ${scriptText('account.reclaim.errgone', '"')},
    unavailable: ${scriptText('account.reclaim.errunavailable', '"')},
    copied: ${scriptText('account.reclaim.copied', '"')},
    copy: ${scriptText('account.reclaim.copy', '"')},
  };
  var current = null;

  function showError(message, confirmAgain) {
    errorEl.textContent = message;
    errorEl.hidden = false;
    againEl.hidden = !confirmAgain;
    errorEl.focus();
  }

  function clearError() {
    errorEl.textContent = '';
    errorEl.hidden = true;
    againEl.hidden = true;
  }

  function slug(id) {
    var s = String(id || '').toLowerCase().replace(/[^a-z0-9-]/g, '').slice(0, 12);
    return s || 'journal';
  }

  function moment(iso) {
    var d = new Date(iso);
    if (isNaN(d.getTime())) return '';
    var x = d.toISOString();
    return x.slice(0, 10) + ' ' + x.slice(11, 16) + ' UTC';
  }

  function rcloneConfig(a) {
    return [
      '[solstone-backup]',
      'type = s3',
      'provider = Cloudflare',
      'access_key_id = ' + a.access_key_id,
      'secret_access_key = ' + a.secret_access_key,
      'session_token = ' + a.session_token,
      'endpoint = ' + a.endpoint,
      'no_check_bucket = true',
      '',
    ].join('\\n');
  }

  function download(name, text) {
    var url = URL.createObjectURL(new Blob([text], { type: 'text/plain' }));
    var link = document.createElement('a');
    link.href = url;
    link.download = name;
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
  }

  function show(access, button) {
    var id = slug(button.dataset.instanceId);
    var file = 'solstone-backup-' + id + '-' + crypto.randomUUID().slice(0, 8) + '.conf';
    var folder = 'solstone-backup-' + id;
    var target = 'solstone-journal-' + id;
    var path = String(access.bucket) + '/' + String(access.prefix).replace(/^\\/+/, '');
    current = { file: file, text: rcloneConfig(access) };
    download(current.file, current.text);
    var expires = moment(access.expires_at);
    // Access issued near the end runs out exactly when the 30 days do, so there is no later file.
    var last = expires && expires === (button.dataset.until || '');
    document.getElementById('reclaim-file-line').textContent = (last ? steps.dataset.fileTemplateLast : steps.dataset.fileTemplate)
      .replace('__FILE__', file)
      .replace('__EXPIRES__', expires)
      .replace('__UNTIL__', button.dataset.until || '');
    document.getElementById('reclaim-cmd-copy').textContent =
      'rclone --config ' + file + ' copy solstone-backup:' + path + ' ' + folder;
    document.getElementById('reclaim-cmd-restore').textContent =
      'restic -r ' + folder + ' restore latest --tag= --tag solstone-kept-before-restore --target ' + target;
    // Include both ordinary and retained journal snapshots. Offload archives in the same
    // repository are skipped. The journal lands under the path it had on the old computer, so the owner
    // finishes the path after the restore folder.
    document.getElementById('reclaim-cmd-setup').textContent =
      'solstone journal setup --accept-existing-journal --journal ' + target + '/';
    steps.hidden = false;
    document.getElementById('reclaim-steps-heading').focus();
  }

  document.querySelectorAll('[data-reclaim-access]').forEach(function (button) {
    button.addEventListener('click', function () {
      clearError();
      button.disabled = true;
      fetch('/backup/reclaim/access', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'same-origin',
        body: JSON.stringify({ id: button.dataset.id }),
      }).then(function (res) {
        if (res.status === 401) return showError(MSG.expired, true);
        if (res.status === 404) return showError(MSG.gone, false);
        if (!res.ok) return showError(MSG.unavailable, false);
        return res.json().then(function (access) { show(access, button); });
      }).catch(function () {
        showError(MSG.unavailable, false);
      }).then(function () {
        button.disabled = false;
      });
    });
  });

  var again = document.querySelector('[data-reclaim-again]');
  if (again) again.addEventListener('click', function () {
    if (current) download(current.file, current.text);
  });

  document.querySelectorAll('[data-copy-for]').forEach(function (button) {
    button.addEventListener('click', function () {
      var code = document.getElementById(button.dataset.copyFor);
      if (!code || !navigator.clipboard) return;
      navigator.clipboard.writeText(code.textContent).then(function () {
        button.textContent = MSG.copied;
        setTimeout(function () { button.textContent = MSG.copy; }, 2000);
      }).catch(function () {});
    });
  });

  window.addEventListener('pagehide', function () { current = null; });
})();`;
}
