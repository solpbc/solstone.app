import { it, expect } from 'vitest';
import { classify, handlePolicy } from '../src/pds-policy.js';
import cases from '../policy/cases.json';

it('maps registration labels locally and distinguishes display collisions from DNS ownership', () => {
  for (const c of cases) {
    const policy = classify(c.input);
    let state = policy.state;
    if (policy.label && [c.claimed, c.generated].includes(policy.label)) state = 'unavailable';
    else if (c.claimed && policy.skeleton === classify(c.claimed).skeleton) state = 'review';
    expect(state, c.input).toBe(c.expect);
  }
});

it('reserves official support before checking the private test allowlist', () => {
  expect(handlePolicy({}, 'suporte-oficial')).toEqual({ error: 'reserved' });
  expect(handlePolicy({}, 'suporteoficialbr')).toEqual({ error: 'policy_declined' });
});
