import { describe, expect, it } from 'vitest';
import { renderEnableSmeConsent, renderEnableSpbConsent, renderEnableSppConsent, renderPaidReturn } from '../src/html.js';

const base = { csrf: 'csrf-1', nonce: 'N', instance: 'abcd1234-efgh-5678-90ab-cdef12345678', consentDisclosure: 'd' };
const signInHref = '/?next=a&next_sig=b';
const email = 'kestrel@example.com';
const last = (state, buyer) => renderPaidReturn({ tag: 'sme', state, buyer });

describe('allow and pay without a sign-in', () => {
  const html = renderEnableSmeConsent({ ...base, payment: {}, buyer: { signInHref } });

  it('offers sign-in before anything else to read or pay', () => {
    const link = html.indexOf('href="/?next=a&amp;next_sig=b"');
    expect(link).toBeGreaterThan(-1);
    expect(link).toBeLessThan(html.indexOf('class="grant"'));
  });

  it('says in view, not in a fold, that the email reaches us and can make a sign-in', () => {
    const inView = html.replace(/<details[\s\S]*?<\/details>/g, '');
    expect(inView).toContain('Stripe gives sol pbc the email you enter when you pay.');
    expect(inView).toContain("or a new one if there isn't one.");
    expect(inView).toContain('no journal content comes with the request');
    expect(html).not.toContain('tied to your sign-in');
  });

  it('keeps the payment part a signed-in owner sees', () => {
    for (const part of ['data-key-info', 'name="start_now"', 'value="pay"']) expect(html).toContain(part);
    const signedIn = renderEnableSmeConsent({ ...base, payment: {} });
    expect(signedIn).toContain('tied to your sign-in');
    for (const part of ['sign in first', 'use an email you can open']) expect(signedIn).not.toContain(part);
  });

  it('says in view, before paying, who else can see the purchase', () => {
    expect(html.replace(/<details[\s\S]*?<\/details>/g, '')).toContain('anyone else who can open it can see your billing details and cancel.');
    expect(html.indexOf('data-email-note')).toBeLessThan(html.indexOf('value="pay"'));
  });

  it('asks a journal that is already covered for nothing but its allow', () => {
    const covered = renderEnableSmeConsent({ ...base, buyer: { signInHref, covered: true } });
    expect(covered).toContain('value="allow"');
    for (const part of ['value="pay"', '$5', 'name="start_now"', 'sign in first']) expect(covered).not.toContain(part);
  });
});

describe('the page after paying without a sign-in', () => {
  it('shows the address and the way to change it to the browser that paid', () => {
    const html = last('paid', { email, canFix: true, csrf: 'csrf-1' });
    expect(html).toContain(email);
    expect(html).toContain('action="/enable/solstone-me/email"');
    expect(html).toContain('value="csrf-1"');
    expect(html).toContain('you can change this once.');
    expect(html).toMatch(/<details class="fold">/);
  });

  it('shows no address and no form to any other browser', () => {
    const html = last('paid', { email: '', canFix: true, csrf: 'csrf-1' });
    expect(html).not.toContain('data-purchase-email');
    expect(html).not.toContain('<form');
    expect(html).toContain('sign in with the email on your purchase');
  });

  it('shows no address while the payment is unconfirmed, and no form once it cannot move', () => {
    expect(last('confirming', { email, canFix: true })).not.toContain(email);
    const fixed = last('paid', { email, canFix: false });
    expect(fixed).toContain(email);
    expect(fixed).not.toContain('<form');
  });

  it.each([['invalid', 'enter an email address like'], ['failed', 'wasn\'t changed. try again.']])('%s: comes back open with the message tied to the field', (problem, words) => {
    const html = last('paid', { email, canFix: true, problem });
    expect(html).toMatch(/<details class="fold" open>/);
    expect(html).toContain('aria-describedby="purchase-email-once purchase-email-error"');
    expect(html).toContain(words);
  });

  it('escapes what was typed at checkout', () => {
    for (const state of ['paid', 'refunded']) expect(last(state, { email: '<img src=x>@example.com', canFix: true })).not.toContain('<img src=x>');
  });

  it('a returned purchase never says the address already has the service', () => {
    const html = last('refunded', { email });
    expect(html).toContain('refunding the full amount');
    expect(html).not.toMatch(/already has|already covered|already subscribed/);
    expect(html).not.toContain('payment received');
  });

  it('the stopped screen makes no claim about a charge', () => {
    const html = last('stopped');
    expect(html).not.toContain('no charge made.');
    expect(html).toContain('<h1');
    expect(html).not.toContain('payment received');
  });

  it('leaves a signed-in owner\'s page as it was', () => {
    for (const part of ['data-purchase-email', 'sign in with the email']) expect(last('paid', null)).not.toContain(part);
  });
});

describe('confidential processing without a sign-in', () => {
  const payment = { planTerms: 'one journal' };
  const html = renderEnableSppConsent({ ...base, onSale: true, payment, buyer: { signInHref } });
  const inView = html.replace(/<details[\s\S]*?<\/details>/g, '');

  it('offers sign-in first, by the service\'s name', () => {
    expect(html).toContain('already have confidential processing?');
    expect(html.indexOf('href="/?next=a&amp;next_sig=b"')).toBeLessThan(html.indexOf('class="grant"'));
    expect(html).not.toContain('solstone.me?');
  });

  it('keeps its acknowledgement and plans, and says in view who else can open the email', () => {
    for (const part of ['name="data_ack"', 'name="plan"', 'value="pay"', 'name="start_now"']) expect(html).toContain(part);
    expect(inView).toContain('Stripe gives sol pbc the email you enter when you pay.');
    expect(inView).toContain('anyone else who can open it can see your billing details and cancel.');
    expect(html).not.toContain('tied to your sign-in');
  });

  it('is unchanged for someone signed in', () => {
    const signedIn = renderEnableSppConsent({ ...base, onSale: true, payment });
    expect(signedIn).toContain('tied to your sign-in');
    for (const part of ['sign in first', 'use an email you can open']) expect(signedIn).not.toContain(part);
  });

  it('names itself on the pages after, and corrects its own purchase', () => {
    const page = (state, buyer) => renderPaidReturn({ tag: 'spp', state, buyer });
    expect(page('stopped')).toContain('confidential processing is still off');
    expect(page('stopped')).not.toContain('solstone.me is still off');
    expect(page('paid', { email, canFix: true, csrf: 'csrf-1' })).toContain('action="/enable/spp/email"');
  });
});

describe('encrypted backup without a sign-in', () => {
  const html = renderEnableSpbConsent({ ...base, payment: {}, buyer: { signInHref } });
  const inView = html.replace(/<details[\s\S]*?<\/details>/g, '');
  const page = (state, buyer) => renderPaidReturn({ tag: 'spb', state, buyer });

  it('offers sign-in first and says which text is agreed to', () => {
    expect(html).toContain('already have encrypted backup?');
    expect(html).toContain('name="consent_disclosure" value="d"');
    expect(renderEnableSpbConsent({ ...base, payment: {} })).not.toContain('consent_disclosure');
  });

  it('says in view, before paying, what restoring takes and what someone else with the email can do', () => {
    for (const part of ['restore your backup', 'see your billing details', 'download the encrypted copy', 'without your recovery key', 'end the backup']) {
      expect(inView).toContain(part);
    }
    expect(html.indexOf('data-email-note')).toBeLessThan(html.indexOf('value="pay"'));
  });

  it('afterwards says the email is needed to restore, and corrects its own purchase', () => {
    const mine = page('paid', { email, canFix: true, csrf: 'csrf-1' });
    expect(mine).toContain('with that email to restore your backup');
    expect(mine).toContain('action="/enable/backup/email"');
    expect(page('paid', { email: '' })).toContain('to restore your backup');
    expect(page('stopped')).toContain('encrypted backup is still off');
  });

  it('when the email could not be changed, shows the one it has and where to get help', () => {
    const declined = page('paid', { email, declined: true });
    expect(declined).toContain(email);
    expect(declined).toContain('nothing changed');
    expect(declined).toContain('support@solstone.app');
    expect(declined).not.toContain('<form');
  });
});
