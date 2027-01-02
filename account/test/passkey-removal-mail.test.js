import { expect, it, vi } from 'vitest';

// Stands in for a translation, which the real messages get only shortly before the feature is on.
vi.mock('../../i18n/account.mjs', async (importOriginal) => {
  const real = await importOriginal();
  const german = (id) => real.accountLocale() === 'de' && id.startsWith('account.lostpasskey.');
  return {
    ...real,
    t: (id, values) => (german(id) ? `DE ${real.t(id, values)}` : real.t(id, values)),
    tPlain: (id, values) => (german(id) ? `DE ${real.tPlain(id, values)}` : real.tPlain(id, values)),
  };
});

import { withRequestLocale } from '../../i18n/account.mjs';
import { sendPasskeyRemovalNotice } from '../src/email.js';

const requestedAt = Date.UTC(2027, 2, 2, 9, 5);
const removesAt = Date.UTC(2027, 2, 9, 9, 5);

async function mail(locale, notice) {
  const EMAIL = { send: vi.fn(async () => ({ messageId: 'sent' })) };
  await withRequestLocale({ locale }, () => sendPasskeyRemovalNotice({ env: { EMAIL }, address: 'person@example.com', ...notice }));
  expect(EMAIL.send).toHaveBeenCalledTimes(1);
  return EMAIL.send.mock.calls[0][0];
}

const times = { requestedAt, removesAt };
const kinds = [
  ['asked', { kind: 'asked', moved: false, ...times }],
  ['the day before', { kind: 'day_before', moved: false, ...times }],
  ['the day before, moved', { kind: 'day_before', moved: true, ...times }],
  ['stopped', { kind: 'stopped' }],
];

it.each(kinds)('%s: says the same in plain text and in html, with no marks or gaps left in it', async (_, notice) => {
  const { subject, text, html } = await mail('en-US', notice);
  const shown = html.replace(/<li[^>]*>/g, ' ').replace(/<[^>]+>/g, ' ').replaceAll('&#39;', "'").replaceAll('&quot;', '"');
  const words = (value) => value.replace(/^(?:\d\.|-) /gm, '').replace(/\s+/g, ' ').replace(/ ([.,])/g, '$1').trim();
  expect(words(shown)).toBe(words(text));
  for (const part of [subject, text, html]) expect(part).not.toMatch(/\[\d\]|undefined|NaN|\{|DE /);
  expect(html).toContain('<html lang="en">');
  if (notice.kind === 'stopped') expect(text).not.toMatch(/UTC/);
  else expect(text).toContain('March 9, 2027, 09:05 UTC');
});

it('gives each email its own subject', async () => {
  const subjects = await Promise.all(kinds.map(async ([, notice]) => (await mail('en-US', notice)).subject));
  expect(new Set(subjects).size).toBe(kinds.length);
});

it.each(kinds)('%s: a translated email carries the whole English one below it', async (_, notice) => {
  const { text: english } = await mail('en-US', notice);
  const { subject, text, html } = await mail('de', notice);
  expect(subject).toMatch(/^DE /);
  const [first, second] = text.split('\n\n----\n\n');
  expect(first).toMatch(/^DE /);
  expect(second).toBe(english);
  expect(html).toContain('<html lang="de">');
  const [, below] = html.split('<div lang="en">');
  expect(below).not.toMatch(/DE /);
  if (notice.kind !== 'stopped') {
    expect(first).toContain('9. März 2027');
    expect(second).toContain('March 9, 2027');
  }
});

it('sends the English email alone, marked as English, where there is no translation', async () => {
  const [, notice] = kinds[0];
  expect(await mail('fr', notice)).toEqual(await mail('en-US', notice));
});
