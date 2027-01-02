import { accountLocale, english, htmlLang, htmlText, nextSentence, t, tPlain } from '../../i18n/account.mjs';

// OTP transactional email via Cloudflare Email Workers send_email binding.
// FROM: support@solstone.app (display: "solstone services"), the one address an owner
// can also write to. No List-Unsubscribe. Every send carries Reply-To support@solstone.app,
// so a reply reaches the support mailbox, as the privacy policy says it does.
// The operator alert alone stays on services@ (no inbound route): support triage keys its
// never-dropped withdrawal rule on that sender, which mail from support@ to itself would lose.

import { closeTimingLine, markedText } from './html.js';
import { formatMomentUtc } from './withdrawal-rules.js';

const FROM_ADDRESS = 'support@solstone.app';
const ALERT_FROM_ADDRESS = 'services@solstone.app';
// Keep display name ASCII across all locales so RFC 5322 From headers never carry raw UTF-8.
const FROM_NAME = english(() => t('account.services.solstoneservices'));
const REPLY_TO = 'support@solstone.app';

// The email names its language, so a screen reader reads it in the right voice. Korean also keeps
// its words whole at line ends, inline because mail apps drop stylesheets.
function mailOpen() {
  const korean = accountLocale() === 'ko' ? ' word-break: keep-all; overflow-wrap: break-word;' : '';
  return `<html lang="${htmlLang()}"><body style="font-family: system-ui, -apple-system, sans-serif; color: #222; max-width: 520px; margin: 0 auto; padding: 24px;${korean}">`;
}

function codeElement(formatted) {
  return `<pre style="font-family: ui-monospace, Menlo, monospace; font-size: 28px; font-weight: 700; color: #1A1A1A; background: #FBEFDD; padding: 16px 20px; border-radius: 8px; margin: 12px 0; letter-spacing: 4px; text-align: center;">${formatted}</pre>`;
}

async function deliver({ env, address, subject, text, html }, sender = FROM_ADDRESS) {
  const response = await env.EMAIL.send({
    to: address,
    from: `${FROM_NAME} <${sender}>`,
    replyTo: REPLY_TO,
    subject,
    text,
    html,
  });
  return { sent: true, messageId: response?.messageId };
}

// kind is 'asked' (the request was just made), 'day_before', or 'stopped' (a passkey stopped it, and
// the times are not given). moved says the date is later than the one first given. Called in the
// language the request was made in, and another language carries the English below it.
export async function sendPasskeyRemovalNotice({ env, address, kind, requestedAt, removesAt, moved }) {
  const write = () => passkeyRemovalMail({ kind, requestedAt, removesAt, moved });
  const mail = write();
  const inEnglish = english(write);
  // An untranslated mail is the English one, once, and says so.
  if (mail.subject === inEnglish.subject) return english(() => deliver({ env, address, ...wrapMail(inEnglish) }));
  return deliver({ env, address, ...wrapMail({
    subject: mail.subject,
    text: `${mail.text}\n\n----\n\n${inEnglish.text}`,
    html: `${mail.html}
  <hr style="border: 0; border-top: 1px solid #ddd; margin: 32px 0;">
  <div lang="en">
${inEnglish.html}
  </div>`,
  }) });
}

function wrapMail({ subject, text, html }) {
  return { subject, text, html: `<!DOCTYPE html>\n${mailOpen()}\n${html}\n</body></html>` };
}

function passkeyRemovalMail({ kind, requestedAt, removesAt, moved }) {
  const id = (name) => `account.lostpasskey.${name}`;
  const moment = (ms) => formatMomentUtc(ms / 1000, accountLocale());
  const values = kind === 'stopped' ? {} : {
    mail1open: { when: moment(removesAt) },
    mail2open: { when: moment(removesAt), asked: moment(requestedAt) },
  };
  const numbered = ['mailstop', 'mailpassword'];
  const [subject, blocks] = {
    asked: ['mail1subject', ['mail1open', 'mailyou', 'mailnotyou', numbered, 'mailnokey', 'mail1close']],
    day_before: [moved ? 'mail2movedsubject' : 'mail2subject',
      [...(moved ? ['mail2moved'] : []), 'mail2open', 'mailyou', 'mailnotyou', numbered, 'mailnokey', 'mail2close']],
    stopped: ['mail3subject', ['mail3open', 'mail3you', 'mail3not', ['mail3used', 'mail3asked', 'mail3either'], 'mail3again', 'mail2close']],
  }[kind];
  const plain = (name) => tPlain(id(name), values[name]).replaceAll(/\[\d\]/g, '');
  const rich = (name) => markedText(id(name), ['<strong>', '</strong>'], values[name]);
  const list = (names) => {
    const tag = names === numbered ? 'ol' : 'ul';
    return `  <${tag}>${names.map((name) => `<li style="margin-bottom: 8px;">${rich(name)}</li>`).join('')}</${tag}>`;
  };
  return {
    subject: tPlain(id(subject)),
    text: [...blocks, 'mailwhy'].map((block) => (Array.isArray(block)
      ? block.map((name, index) => `${block === numbered ? `${index + 1}.` : '-'} ${plain(name)}`).join('\n')
      : plain(block))).join('\n\n'),
    html: `${blocks.map((block) => (Array.isArray(block) ? list(block) : `  <p>${rich(block)}</p>`)).join('\n')}
  <p style="color: #666; font-size: 14px;">${rich('mailwhy')}</p>`,
  };
}

export async function sendOtpEmail({ env, address, code }) {
  const formatted = `${code.slice(0, 3)} ${code.slice(3)}`;
  const subject = tPlain('account.mail.yoursolpbcsignincode', { code: formatted });
  const text = `${t('account.mail.yoursolpbcsignincodeis')}

    ${formatted}

${t('account.mail.itexpiresin10minutes')}

${t('account.mail.ifyoudidntrequestthisyoucanignorethisemail')}`;
  const html = `<!DOCTYPE html>
${mailOpen()}
  <p>${htmlText('account.mail.yoursolpbcsignincodeis')}</p>
  ${codeElement(formatted)}
  <p>${htmlText('account.mail.itexpiresin10minutes')}</p>
  <p>${htmlText('account.mail.ifyoudidntrequestthisyoucanignorethisemail')}</p>
</body></html>`;
  return deliver({ env, address, subject, text, html });
}

export async function sendDeletionProofEmail({ env, address, code, purpose, deadline = '' }) {
  const formatted = `${code.slice(0, 3)} ${code.slice(3)}`;
  if (purpose === 'export') {
    const subject = tPlain('account.mail.confirmyourdownloadfromsolstoneservices', { code: formatted });
    const text = `${t('account.mail.yourequestedacopyofthedataheldwithyoursolstone')}

${t('account.mail.enterthiscodetocontinue')}

${formatted}

${t('account.mail.itexpiresin10minutes')}

${t('account.mail.ifyoudidnotrequestthisyoucanignorethisemail')}`;
    const html = `<!DOCTYPE html>
${mailOpen()}
  <p>${htmlText('account.mail.yourequestedacopyofthedataheldwithyoursolstone')}</p>
  <p>${htmlText('account.mail.enterthiscodetocontinue')}</p>
  ${codeElement(formatted)}
  <p>${htmlText('account.mail.itexpiresin10minutes')}</p>
  <p>${htmlText('account.mail.ifyoudidnotrequestthisyoucanignorethisemail')}</p>
</body></html>`;
    return deliver({ env, address, subject, text, html });
  }
  if (purpose === 'credential-change') {
    const subject = tPlain('account.mail.verifyachangetoyoursignin', { code: formatted });
    const text = `${t('account.mail.yourequestedachangetoyourpasskeysoremailaddres')}

${t('account.mail.enterthiscodetocontinue')}

${formatted}

${t('account.mail.itexpiresin10minutes')}

${t('account.mail.ifyoudidnotrequestthisyoucanignorethisemail')}`;
    const html = `<!DOCTYPE html>
${mailOpen()}
  <p>${htmlText('account.mail.yourequestedachangetoyourpasskeysoremailaddres')}</p>
  <p>${htmlText('account.mail.enterthiscodetocontinue')}</p>
  ${codeElement(formatted)}
  <p>${htmlText('account.mail.itexpiresin10minutes')}</p>
  <p>${htmlText('account.mail.ifyoudidnotrequestthisyoucanignorethisemail')}</p>
</body></html>`;
    return deliver({ env, address, subject, text, html });
  }
  // The owner closes a sign-in and keeps it; "delete" is kept for what is gone for good.
  const keeping = purpose === 'cancel';
  const subject = tPlain('account.mail.confirmyoursignin', { action: keeping ? tPlain('account.mail.keeping') : tPlain('account.mail.closing'), code: formatted });
  const lines = keeping
    ? [
        t('account.deletion.youaskedkeepyoursigninat'),
        t('account.mail.enterthiscodetocontinue'),
        formatted,
        t('account.mail.itexpiresin10minutes2', { deadlineNotice: deadline ? nextSentence(t('account.mail.yoursigninclosesatunlessyouconfirmbeforethen', { deadline })) : '' }),
        t('account.deletion.ifyoudidntaskforthis'),
      ]
    : [
        t('account.deletion.youaskedcloseyoursigninat'),
        t('account.mail.enterthiscodetocontinue'),
        formatted,
        t('account.deletion.itexpiresin10minutesafteryou'),
        closeTimingLine(),
        t('account.deletion.closingyoursignindoesnttouch'),
        t('account.deletion.ifyoudidntaskforthis'),
      ];
  const text = lines.join('\n\n');
  const html = `<!DOCTYPE html>
${mailOpen()}
${lines.map((line) => (line === formatted
    ? `  ${codeElement(formatted)}`
    : `  <p>${line}</p>`)).join('\n')}
</body></html>`;
  return deliver({ env, address, subject, text, html });
}

export async function sendVerifyEmail({ env, address, code }) {
  const formatted = `${code.slice(0, 3)} ${code.slice(3)}`;
  const subject = tPlain('account.mail.verifyyoursolpbcemail', { code: formatted });
  const text = `${t('account.mail.toverifythisemailaddressforyoursolpbcsigninent')}

    ${formatted}

${t('account.mail.itexpiresin10minutes')}

${t('account.mail.ifyoudidntrequestthisyoucanignorethisemail')}`;
  const html = `<!DOCTYPE html>
${mailOpen()}
  <p>${htmlText('account.mail.toverifythisemailaddressforyoursolpbcsigninent')}</p>
  ${codeElement(formatted)}
  <p>${htmlText('account.mail.itexpiresin10minutes')}</p>
  <p>${htmlText('account.mail.ifyoudidntrequestthisyoucanignorethisemail')}</p>
</body></html>`;
  return deliver({ env, address, subject, text, html });
}

export function sendRenewalNoticeEmail(message) {
  return deliver(message);
}

export function sendOperatorAlertEmail(message) {
  return deliver(message, ALERT_FROM_ADDRESS);
}
