// Until the naming policy is approved, only explicitly configured fixtures
// can be reserved. The input here is one canonical DNS A-label.
const infrastructure = new Set(['www', 'bridge', 'zone-watch-probe', 'mail', 'ns1', 'ns2', 'agent', 'pds', 'relay', 'status', 'atproto']);
const labelShape = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;

export function validLabel(label) {
  if (typeof label !== 'string' || !labelShape.test(label)) return false;
  try {
    return new URL('https://' + label + '.solstone.me').hostname === label + '.solstone.me';
  } catch {
    return false;
  }
}

export function handlePolicy(env, label) {
  if (!validLabel(label)) return { error: 'invalid_name' };
  if (infrastructure.has(label)) return { error: 'reserved' };
  if (!(env.PDS_TEST_LABELS || '').split(',').includes(label)) return { error: 'policy_declined' };
  return { version: 'restricted-1' };
}
