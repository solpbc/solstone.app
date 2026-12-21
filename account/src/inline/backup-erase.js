import { explicitLocaleSlug, scriptText } from '../../../i18n/account.mjs';
import { signBackupErasure } from '../spb-recovery-proof.js';

// Browser-side proof orchestration for erasing one journal's encrypted backup.
// Recovery keys are normalized and signed locally via signBackupErasure (imported
// directly from spb-recovery-proof.js so there is one derivation/signing source)
// and cleared immediately in finally; only the single-use signature is POSTed.

export function backupEraseJs() {
  const slug = explicitLocaleSlug();
  const langSuffix = slug ? JSON.stringify(`&lang=${encodeURIComponent(slug)}`) : "''";
  return `(function () {
  var root = document.getElementById('backup-erase-root');
  if (!root) return;
  var instanceId = root.dataset.instanceId || '';
  var proofMode = root.dataset.proofMode || '';
  var hasRecoveryOption = proofMode === 'both';

  var errorEl = document.getElementById('erase-error');
  var ackEl = document.getElementById('erase-ack');
  var passkeyBtn = document.querySelector('[data-erase-passkey]');
  var keyInput = document.getElementById('erase-recovery-key');
  var keyProgress = document.getElementById('erase-key-progress');
  var keyBtn = document.querySelector('[data-erase-key-submit]');

  var MSG = {
    ackRequired: ${scriptText('account.backuperase.errackrequired', '"')},
    passkeyCancelled: ${scriptText('account.backuperase.errpasskeycancelled', '"')},
    passkeyTooNewBoth: root.dataset.errPasskeyTooNewBoth || '',
    passkeyTooNewOnly: root.dataset.errPasskeyTooNewOnly || '',
    passkeyUnavailableBoth: ${scriptText('account.backuperase.errpasskeyunavailableboth', '"')},
    passkeyUnavailableOnly: ${scriptText('account.backuperase.errpasskeyunavailableonly', '"')},
    keyMalformed: ${scriptText('account.backuperase.errrecoverykeymalformed', '"')},
    keyMismatch: root.dataset.errKeyMismatch || '',
    stateConflict: ${scriptText('account.backuperase.errstateconflict', '"')},
    rateLimited: ${scriptText('account.backuperase.errratelimited', '"')},
    storageUnavailable: ${scriptText('account.backuperase.errstorageunavailable', '"')},
    erasureUnavailable: ${scriptText('account.backuperase.errerasureunavailable', '"')},
    finishCheckStatus: ${scriptText('account.backuperase.finishcheckstatus', '"')},
    keyProgressCount: root.dataset.keyProgressTemplate || '',
    keyProgressReady: ${scriptText('account.backuperase.keyprogressready', '"')},
  };

  ${signBackupErasure.toString()}

  function showError(message) {
    if (!errorEl) return;
    errorEl.textContent = message;
    errorEl.hidden = false;
    errorEl.focus();
  }

  function clearError() {
    if (!errorEl) return;
    errorEl.textContent = '';
    errorEl.hidden = true;
  }

  function setBusy(busy) {
    if (passkeyBtn) passkeyBtn.disabled = busy;
    if (keyBtn) keyBtn.disabled = busy;
  }

  function statusUrl(receiptId) {
    return '/services/backup/erase/' + encodeURIComponent(instanceId)
      + '/status?id=' + encodeURIComponent(receiptId) + ${langSuffix};
  }

  function normalizeCrockford(raw) {
    var out = '';
    for (var i = 0; i < raw.length; i++) {
      if (raw.charCodeAt(i) > 127) continue;
      var ch = raw[i].toUpperCase();
      if (ch === 'I' || ch === 'L') ch = '1';
      else if (ch === 'O') ch = '0';
      if ('0123456789ABCDEFGHJKMNPQRSTVWXYZ'.indexOf(ch) !== -1) out += ch;
    }
    return out;
  }

  function updateKeyProgress() {
    if (!keyInput || !keyProgress) return;
    var norm = normalizeCrockford(keyInput.value || '');
    var ready = norm.length === 64;
    if (ready) {
      keyProgress.textContent = MSG.keyProgressReady;
      keyProgress.classList.add('valid');
    } else {
      keyProgress.textContent = MSG.keyProgressCount.replace('__COUNT__', String(norm.length));
      keyProgress.classList.remove('valid');
    }
  }

  function toBase64Url(buffer) {
    var bytes = new Uint8Array(buffer);
    var binary = '';
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, '');
  }

  function fromBase64Url(value) {
    var padded = value.replace(/-/g, '+').replace(/_/g, '/');
    padded += value.length % 4 === 2 ? '==' : value.length % 4 === 3 ? '=' : '';
    var binary = atob(padded);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }

  function mapServerError(status, body, method) {
    var code = body && typeof body.error === 'string' ? body.error : '';
    if (code === 'ack_required') return MSG.ackRequired;
    if (code === 'earlier_passkey_required') {
      var tooNew = hasRecoveryOption ? MSG.passkeyTooNewBoth : MSG.passkeyTooNewOnly;
      return tooNew || MSG.stateConflict;
    }
    if (code === 'invalid_proof') {
      if (method === 'recovery_key') return MSG.keyMismatch;
      return hasRecoveryOption ? MSG.passkeyUnavailableBoth : MSG.passkeyUnavailableOnly;
    }
    if (code === 'rate_limited' || status === 429) return MSG.rateLimited;
    if (code === 'storage_unavailable') return MSG.storageUnavailable;
    if (code === 'erasure_unavailable' || status === 503) return MSG.erasureUnavailable;
    return MSG.stateConflict;
  }

  function postJson(path, payload) {
    return fetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      credentials: 'same-origin',
      body: JSON.stringify(payload),
    }).then(function (res) {
      return res.json().catch(function () { return {}; }).then(function (body) {
        return { ok: res.ok, status: res.status, body: body };
      });
    });
  }

  function requireAck() {
    if (!ackEl || ackEl.checked) return true;
    showError(MSG.ackRequired);
    ackEl.focus();
    return false;
  }

  if (ackEl) {
    ackEl.addEventListener('change', function () {
      if (ackEl.checked && errorEl && errorEl.textContent === MSG.ackRequired) clearError();
    });
  }

  if (keyInput) {
    keyInput.addEventListener('input', updateKeyProgress);
    updateKeyProgress();
  }

  if (passkeyBtn) {
    passkeyBtn.addEventListener('click', async function () {
      clearError();
      if (!requireAck()) return;
      if (typeof window.PublicKeyCredential !== 'function' || !navigator.credentials) {
        showError(hasRecoveryOption ? MSG.passkeyUnavailableBoth : MSG.passkeyUnavailableOnly);
        return;
      }
      setBusy(true);
      try {
        var start;
        try {
          start = await postJson('/services/backup/erase/start', {
            instance_id: instanceId,
            method: 'passkey',
            ack_sole_copy: true,
          });
        } catch (_) {
          showError(MSG.erasureUnavailable);
          return;
        }
        if (!start.ok || !start.body || !start.body.options) {
          showError(mapServerError(start.status, start.body, 'passkey'));
          return;
        }
        var opts = Object.assign({}, start.body.options);
        opts.challenge = fromBase64Url(opts.challenge);
        opts.allowCredentials = (opts.allowCredentials || []).map(function (item) {
          return Object.assign({}, item, { id: fromBase64Url(item.id) });
        });
        var credential;
        try {
          credential = await navigator.credentials.get({ publicKey: opts });
        } catch (err) {
          var name = err && err.name ? err.name : '';
          if (name === 'NotAllowedError' || name === 'AbortError') {
            showError(MSG.passkeyCancelled);
          } else {
            showError(hasRecoveryOption ? MSG.passkeyUnavailableBoth : MSG.passkeyUnavailableOnly);
          }
          return;
        }
        if (!credential || !credential.response) {
          showError(MSG.passkeyCancelled);
          return;
        }
        var assertion = {
          id: credential.id,
          rawId: toBase64Url(credential.rawId),
          type: credential.type || 'public-key',
          clientExtensionResults: credential.getClientExtensionResults ? credential.getClientExtensionResults() : {},
          response: {
            clientDataJSON: toBase64Url(credential.response.clientDataJSON),
            authenticatorData: toBase64Url(credential.response.authenticatorData),
            signature: toBase64Url(credential.response.signature),
            userHandle: credential.response.userHandle ? toBase64Url(credential.response.userHandle) : null,
          },
        };
        var finish;
        try {
          finish = await postJson('/services/backup/erase/finish', {
            instance_id: instanceId,
            id: start.body.id,
            assertion: assertion,
          });
        } catch (_) {
          showError(MSG.finishCheckStatus);
          return;
        }
        if (!finish.ok || !finish.body || !finish.body.id) {
          showError(mapServerError(finish.status, finish.body, 'passkey'));
          return;
        }
        location.href = statusUrl(finish.body.id);
      } catch (_) {
        showError(hasRecoveryOption ? MSG.passkeyUnavailableBoth : MSG.passkeyUnavailableOnly);
      } finally {
        setBusy(false);
      }
    });
  }

  if (keyBtn && keyInput) {
    keyBtn.addEventListener('click', async function () {
      clearError();
      if (!requireAck()) return;
      var entered = keyInput.value || '';
      if (normalizeCrockford(entered).length !== 64) {
        showError(MSG.keyMalformed);
        keyInput.focus();
        return;
      }
      setBusy(true);
      try {
        var start = await postJson('/services/backup/erase/start', {
          instance_id: instanceId,
          method: 'recovery_key',
          ack_sole_copy: true,
        });
        if (!start.ok || !start.body || !start.body.challenge) {
          showError(mapServerError(start.status, start.body, 'recovery_key'));
          return;
        }
        var signature;
        try {
          signature = await signBackupErasure(entered, start.body);
        } catch (err) {
          showError(err && err.message === 'invalid_key' ? MSG.keyMalformed : MSG.stateConflict);
          return;
        } finally {
          entered = '';
          keyInput.value = '';
          updateKeyProgress();
        }
        var finish;
        try {
          finish = await postJson('/services/backup/erase/finish', {
            instance_id: instanceId,
            id: start.body.id,
            signature: signature,
          });
        } catch (_) {
          showError(MSG.finishCheckStatus);
          return;
        }
        if (!finish.ok || !finish.body || !finish.body.id) {
          showError(mapServerError(finish.status, finish.body, 'recovery_key'));
          return;
        }
        location.href = statusUrl(finish.body.id);
      } catch (_) {
        showError(MSG.stateConflict);
      } finally {
        entered = '';
        keyInput.value = '';
        updateKeyProgress();
        setBusy(false);
      }
    });
  }
})();`;
}
