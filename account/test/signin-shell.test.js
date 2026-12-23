import { describe, expect, it, vi } from 'vitest';
import { countText } from '../../i18n/account.mjs';
import { esc, renderSignInShell } from '../src/html.js';

vi.mock('../../i18n/account.mjs', async (importOriginal) => {
  const actual = await importOriginal();
  return { ...actual, countText: vi.fn(actual.countText) };
});

const shell = (sessionCount) => renderSignInShell({ sessionCount, passkeyCount: 0 });

describe('the session count on the sign-in page', () => {
  it('gives the message the number to count with', () => {
    for (const count of [1, 2]) {
      countText.mockClear();
      const html = shell(count);
      expect(countText.mock.calls).toEqual([['account.portal.sessionsactive', { count }]]);
      expect(html).toContain(`<span class="meta" style="margin:0">${esc(countText.mock.results[0].value)}</span>`);
    }
  });

  it('escapes markup in the message', () => {
    countText.mockReturnValueOnce('<b>2</b> & more');
    const html = shell(2);
    expect(html).toContain('&lt;b&gt;2&lt;/b&gt; &amp; more');
    expect(html).not.toContain('<b>2</b>');
  });
});
