import { describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { resetDb, seedSession, seedAccount, makeTestEnv } from './helpers.js';

describe('goodbye page', () => {
  it('returns a signed-in visitor home without clearing the cookie', async () => {
    await resetDb();
    const testEnv = makeTestEnv();
    const {accountId} = await seedAccount({testEnv});
    const {cookie} = await seedSession(accountId, {testEnv});
    const response = await worker.fetch(new Request('https://services.solstone.app/goodbye', {headers: {cookie}}), testEnv);
    expect(response.status).toBe(303);
    expect(response.headers.get('Location')).toBe('/');
    expect(response.headers.get('Set-Cookie')).toBeNull();
    expect(response.headers.get('Cache-Control')).toBe('no-store');
  });
  it('renders the signed-out copy', async () => {
    const response = await worker.fetch(new Request('https://services.solstone.app/goodbye'), makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>signed out.</h1>');
    expect(body).toContain('<p class="lead">see you next time.</p>');
    expect(body).toContain('<a class="btn secondary" href="/">start over</a>');
  });
});
