import { sweepRetiredHandles } from './pds-handles.js';
import {
  getMcpBridgeBindingLabel,
  listMcpBridgeBindingLabels,
  listMcpBridgeHostnameLedgerLabels,
} from './db.js';
import {
  applyLabelBatch,
  classifySolstoneMeOrphans,
  listZoneRecords,
  solstoneMeDnsReady,
} from './solstone-me-dns.js';

export async function runSolstoneMeOrphanDnsSweep(env, hooks = {}) {
  try {
    if (!solstoneMeDnsReady(env)) {
      console.error(JSON.stringify({ event: 'solstone_me_orphan_dns_sweep', reason: 'not_configured' }));
      return;
    }

    const listRes = await listZoneRecords(env);
    if (!listRes.ok) {
      const reason = ['list_failed', 'list_incomplete', 'timeout'].includes(listRes.reason)
        ? listRes.reason
        : 'list_failed';
      console.error(JSON.stringify({ event: 'solstone_me_orphan_dns_sweep', reason }));
      return;
    }

    if (!await sweepRetiredHandles(env, listRes.records).catch(() => false)) {
      console.error(JSON.stringify({ event: "solstone_me_orphan_dns_sweep", reason: "txt_cleanup_failed" }));
    }
    const [bindingLabels, ledgerLabels] = await Promise.all([
      listMcpBridgeBindingLabels(env.DB),
      listMcpBridgeHostnameLedgerLabels(env.DB),
    ]);

    const orphans = classifySolstoneMeOrphans(listRes.records, bindingLabels, ledgerLabels);

    if (typeof hooks?.afterClassify === 'function') {
      await hooks.afterClassify(orphans);
    }

    const recordsByName = new Map();
    for (const rec of listRes.records) {
      if (!rec?.name) continue;
      if (!recordsByName.has(rec.name)) {
        recordsByName.set(rec.name, []);
      }
      recordsByName.get(rec.name).push(rec);
    }

    for (const orphanHostname of orphans) {
      const label = orphanHostname.slice(0, 8);
      const existing = await getMcpBridgeBindingLabel(env.DB, label);
      if (existing) continue;

      const records = recordsByName.get(orphanHostname) || [];
      const deletes = records
        .filter((r) => r.type === 'CAA' || r.type === 'A')
        .map((r) => ({ id: r.id }));

      if (deletes.length === 0) continue;

      const batchRes = await applyLabelBatch(env, {
        deletes,
        patches: [],
        posts: [],
      });

      if (!batchRes.ok) {
        const reason = batchRes.reason === 'timeout' ? 'timeout' : 'batch_failed';
        console.error(JSON.stringify({ event: 'solstone_me_orphan_dns_sweep', reason }));
      }
    }
  } catch {
    console.error(JSON.stringify({ event: 'solstone_me_orphan_dns_sweep', reason: 'sweep_failed' }));
  }
}
