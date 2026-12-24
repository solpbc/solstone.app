import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { codeRequestJs } from '../src/inline/code-request.js';
import { t } from '../../i18n/account.mjs';

// Runs the script both code-request forms share against stand-ins for the page and the widget.
function openForm({ requestSubmit = true, visit = 'navigate' } = {}) {
  const on = (target) => (name, listener) => { (target[name] ||= []).push(listener); };
  const events = { form: {}, email: {}, window: {} };
  const token = { value: '' };
  const note = { textContent: '', className: 'notice' };
  const noCode = { hidden: false };
  const page = { note, noCode, token, submitted: 0, resets: 0 };
  const email = { addEventListener: on(events.email) };
  const form = {
    querySelector: (selector) => (selector.includes('email') ? email : token),
    addEventListener: on(events.form),
    ...(requestSubmit && { requestSubmit: () => page.press() }),
    submit: () => { page.submitted++; },
  };
  const window = {
    addEventListener: on(events.window),
    turnstile: { reset: () => { page.resets++; token.value = ''; } },
  };
  const document = {
    querySelector: () => ({ closest: () => form }),
    getElementById: (id) => (id === 'check-note' ? note : noCode),
  };
  page.press = () => {
    let stopped = false;
    for (const listener of events.form.submit) listener({ preventDefault: () => { stopped = true; } });
    if (!stopped) page.submitted++;
  };
  page.pass = () => { token.value = 'token'; window.codeCheckDone(); };
  page.fail = () => window.codeCheckFailed();
  page.ask = () => window.codeCheckAsking();
  page.touchEmail = () => events.email.pointerdown.forEach((listener) => listener({}));
  const show = (persisted) => events.window.pageshow.forEach((listener) => listener({ persisted }));
  page.restore = () => show(true);
  page.loaded = () => show(false);
  const performance = { getEntriesByType: () => [{ type: visit }] };
  new Function('window', 'document', 'performance', codeRequestJs())(window, document, performance);
  return page;
}
const WAITING = t('account.signin.waitingforcheck');

describe('continue waits for the bot check', () => {
  beforeEach(() => { vi.useFakeTimers(); });
  afterEach(() => { vi.useRealTimers(); });

  it('holds an early press and submits it once when the check passes', () => {
    const page = openForm();
    page.press();
    expect(page.submitted).toBe(0);
    expect(page.note.textContent).toBe(WAITING);
    page.pass();
    expect(page.submitted).toBe(1);
    page.pass();
    vi.advanceTimersByTime(60_000);
    page.pass();
    expect(page.submitted).toBe(1);
  });

  it('submits straight away once the check has passed, and never on its own', () => {
    const page = openForm();
    page.pass();
    expect(page.submitted).toBe(0);
    page.press();
    page.press();
    expect(page.submitted).toBe(1);
  });

  it('drops a held press when the person goes back to the email field', () => {
    const page = openForm();
    page.press();
    page.touchEmail();
    page.pass();
    vi.advanceTimersByTime(60_000);
    expect(page.submitted).toBe(0);
    expect(page.note.textContent).toBe('');
  });

  it.each([
    ['fails', (page) => page.fail()],
    ['never finishes', () => vi.advanceTimersByTime(15_000)],
  ])('hands a held press to the server when the check %s, once', (_, happens) => {
    const page = openForm();
    page.press();
    happens(page);
    expect(page.submitted).toBe(1);
    page.pass();
    page.press();
    expect(page.submitted).toBe(1);
  });

  it('lets a press through when the check had already failed, so the server can say so', () => {
    const page = openForm();
    page.fail();
    expect(page.submitted).toBe(0);
    page.press();
    expect(page.submitted).toBe(1);
  });

  it('keeps waiting while the check is asking the person for something', () => {
    const page = openForm();
    page.press();
    page.ask();
    vi.advanceTimersByTime(60_000);
    expect(page.note.textContent).toBe(WAITING);
    page.pass();
    expect(page.submitted).toBe(1);
  });

  it('takes a fresh check before another try, after a submit that went nowhere or a return to the page', () => {
    for (const comeBack of [() => vi.advanceTimersByTime(12_000), (page) => page.restore()]) {
      const page = openForm();
      page.pass();
      page.press();
      comeBack(page);
      expect(page.resets).toBe(1);
      page.press();
      expect(page.submitted).toBe(1);
      page.pass();
      expect(page.submitted).toBe(2);
    }
  });

  it('waits for the fresh check after going back from a failed one', () => {
    const page = openForm();
    page.fail();
    page.press();
    page.restore();
    page.press();
    expect(page.submitted).toBe(1);
    page.pass();
    expect(page.submitted).toBe(2);
  });

  it('stops a second press in a browser without requestSubmit too', () => {
    const page = openForm({ requestSubmit: false });
    page.press();
    page.pass();
    page.press();
    expect(page.submitted).toBe(1);
  });

  it('asks for a fresh check when going back reloads the page, and keeps an early press', () => {
    const page = openForm({ visit: 'back_forward' });
    page.press();
    page.loaded();
    expect(page.resets).toBe(1);
    expect(page.submitted).toBe(0);
    page.pass();
    expect(page.submitted).toBe(1);
  });

  it('leaves the check alone on an ordinary load, or once the form has gone', () => {
    const first = openForm();
    first.loaded();
    const back = openForm({ visit: 'back_forward' });
    back.pass();
    back.press();
    back.loaded();
    expect([first.resets, back.resets]).toEqual([0, 0]);
  });

  it('drops the last no-code message when the page is restored', () => {
    const page = openForm();
    page.restore();
    expect(page.noCode.hidden).toBe(true);
  });
});
