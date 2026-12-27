import assert from 'node:assert/strict';
import test from 'node:test';
import { BINDINGS_SQL, LEDGER_SQL, runSolstoneMeDnsCli } from '../account/scripts/solstone-me-dns.mjs';
import { bindings, ledger, zone, expectedOrphans } from '../account/test/dns-status-fixture.js';

test('plain Node reports the sweep candidates and previews a relay move without writes', async t => {
  const methods = [];
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    methods.push(init.method);
    return Response.json({
      success: true, result: zone, result_info: { total_pages: 1, total_count: zone.length },
    });
  });
  const rows = new Map([[BINDINGS_SQL, bindings], [LEDGER_SQL, ledger]]);
  let output = '';
  const deps = {
    env: { SOLSTONE_ME_ZONE_ID: 'zone', SOLSTONE_ME_DNS_API_TOKEN: 'fake' },
    readWranglerOutput: async sql => JSON.stringify([{ success: true, results: rows.get(sql) }]),
    writeOut: s => { output += s; },
    writeErr: assert.fail,
  };
  assert.equal(await runSolstoneMeDnsCli(['status', '--addresses', '192.0.2.1'], deps), 1);
  assert.deepEqual(output.trim().split('\n'), ['address liveaaaa pin=true match=true', 'orphans', ...expectedOrphans]);

  output = '';
  assert.equal(await runSolstoneMeDnsCli(['relay-address', '--from', '192.0.2.1', '--to', '192.0.2.2'], deps), 0);
  assert.equal(output, 'address liveaaaa patch 1 delete 0\n');
  assert.deepEqual(methods, ['GET', 'GET']);
});
