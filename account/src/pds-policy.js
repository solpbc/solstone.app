import policyModule from '../policy/policy.wasm';

const encoder = new TextEncoder();
const decoder = new TextDecoder();

export function classify(input,domain=false) {
  if (typeof input !== 'string' || input.length > 1024) return { state: 'invalid' };
  const raw = encoder.encode(input);
  if (raw.length > 1024) return { state: 'invalid' };
  const wasm = new WebAssembly.Instance(policyModule).exports;
  const offset = wasm.buffer();
  new Uint8Array(wasm.memory.buffer, offset, raw.length).set(raw);
  const n = wasm.classify(raw.length,domain);
  if (!n) return { state: 'invalid' };
  return JSON.parse(decoder.decode(new Uint8Array(wasm.memory.buffer, offset, n)));
}

export function handlePolicy(env, input) {
  const policy = classify(input);
  if (policy.state === 'invalid') return { error: 'invalid_name', reason: policy.reason };
  if (policy.state === 'unavailable') return { error: 'reserved' };
  if (!(env.PDS_TEST_LABELS || '').split(',').includes(policy.label)) return { error: 'policy_declined' };
  return policy;
}
