import { expect, it, vi } from 'vitest';
import { normalizeCode } from '../src/crypto.js';
import { sendOtpEmail } from '../src/email.js';
import { codePattern } from '../src/html.js';

// How a browser applies a field's pattern.
const accepts = (value) => new RegExp(`^(?:${codePattern})$`, 'v').test(value);

it('takes a code as the email shows it, and however it is typed', async () => {
  const EMAIL = { send: vi.fn(async () => ({})) };
  await sendOtpEmail({ env: { EMAIL }, address: 'person@example.com', code: '123456' });
  const shown = EMAIL.send.mock.calls[0][0].html.match(/<pre[^>]*>([^<]+)</)[1];
  for (const value of [shown, '123456', ' 123 456 ', '１２３ ４５６']) {
    expect(accepts(value), value).toBe(true);
    expect(normalizeCode(value), value).toBe('123456');
  }
  expect(accepts('12345a')).toBe(false);
});
