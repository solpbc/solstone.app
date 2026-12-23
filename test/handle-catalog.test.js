import assert from 'node:assert/strict';
import { test } from 'node:test';
import { handleRules } from '../i18n/handles.mjs';

function catalog(role) {
  const rows = { roles: role, brand: 'official', blocked: 'threatlabel' };
  return { messages: Object.entries(rows).map(([key, value]) => ({
    id: 'account.handles.' + key,
    translations: value ? [{
      locale: 'pt-BR', branches: [{ pattern: [{ kind: 'text', value }] }],
    }] : [],
  })) };
}

test('a missing or malformed whole label cannot fall back to English or split into words', () => {
  assert.throws(() => handleRules(catalog(null), ['pt-BR']), /account.handles.roles for pt-BR/);
  for (const invalid of ['two words', 'test\uFE0F', 'ｔｅｓｔ', 'a'.repeat(25)]) {
    assert.throws(() => handleRules(catalog(invalid), ['pt-BR']), /Invalid whole label/, invalid);
  }
});

test('only effective handle rules change the version of a pending hold', () => {
  const rules = data => handleRules(data, ['pt-BR']);
  const before = catalog('firstrole, otherrole');
  const after = catalog('otherrole, firstrole');
  after.messages.push({ id: 'account.other' });
  after.messages[0].translations.push({ locale: 'id', branches: [] });
  assert.equal(rules(before), rules(after));
  const version = data => rules(data).match(/const VERSION: &str = "([^"]+)"/)[1];
  assert.notEqual(version(before), version(catalog('firstrole')));
});
