import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import {
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedSession,
} from './helpers.js';

describe('services catalog', () => {
  beforeEach(async () => {
    await resetDb();
  });

  it('renders the public catalog at the root without redirecting to sign-in', async () => {
    const response = await worker.fetch(new Request('https://services.solstone.app/'), makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(response.status).toBeLessThan(300);
    expect(body).toContain('solstone services');
    for (const name of ['private network', 'encrypted backup', 'notifications', 'confidential processing', 'scout']) {
      expect(body).toContain(name);
    }
    expect(body).toContain('$20');
    expect(body).toContain('$48');
    expect(body).toContain('one encrypted backup subscription covers all the journals you connect with this sign-in.');
    expect(body).toContain('built in');
    expect(body).toContain('<span class="tag free">scouts</span>');
    expect(body).toContain('available to approved scouts. think off your device on confidential hardware sol pbc runs. the service retains no prompt or response content.');
    expect(body).toContain('<span class="tag free">program</span>');
    expect(body).toContain('the tester program. approved scouts can enable confidential processing.');
    expect(body).toContain('your journal is always private, only yours.');
    expect(body).toContain('href="/?signin"');
    expect(body).not.toContain("sign in only to manage what you've turned on");
    expect(body).toContain('href="/transparency"');
    expect(body).not.toContain('action="/signin/start"');
  });

  it('omits the retired sealed container from public and signed-in catalogs', async () => {
    const testEnv = makeTestEnv();
    const publicResponse = await worker.fetch(new Request('https://services.solstone.app/'), testEnv);
    const publicBody = await publicResponse.text();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const signedInResponse = await worker.fetch(catalogRequest(session.cookie), testEnv);
    const signedInBody = await signedInResponse.text();

    for (const body of [publicBody, signedInBody]) {
      expect(body).not.toContain('sealed container');
      expect(body).not.toContain('/sealed-container');
    }
  });

  it('renders the signed-in catalog with no-store, account rows, and active service signals', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    await seedEntitlement({ accountId: account.accountId, service: 'spl_hosted', status: 'active' });
    await seedEntitlement({ accountId: account.accountId, service: 'spp_hosted', status: 'active', source: 'comp' });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await worker.fetch(catalogRequest(session.cookie), testEnv);
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    expect(body).toContain('your services');
    expect(body).toContain('class="pill');
    expect(body).toContain('href="/sign-in"');
    expect(body).toContain('href="/transparency"');
    expect(body).toMatch(/href="\/private-network"[\s\S]*?<span class="pill on"><span class="dot"><\/span>on<\/span>/);
    expect(body).toMatch(/href="\/notifications"[\s\S]*?<span class="tag builtin">built in<\/span>/);
    expect(body).toMatch(/href="\/confidential-processing"[\s\S]*?<span class="pill on"><span class="dot"><\/span>available<\/span>/);
    expect(extractCatalogRow(body, '/scout')).toContain('<span class="tag free">program</span>');
    expect(body).not.toContain('last seen');
  });

  it('renders a lapsed confidential-processing entitlement as not available', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    await seedEntitlement({
      accountId: account.accountId,
      service: 'spp_hosted',
      status: 'lapsed',
      source: 'comp',
    });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await worker.fetch(catalogRequest(session.cookie), testEnv);
    const sppRow = extractCatalogRow(await response.text(), '/confidential-processing');

    expect(response.status).toBe(200);
    expect(sppRow).toContain('<span class="pill off"><span class="dot"></span>not available</span>');
  });

  it('shows a past-due backup as on only while the broker still serves it, like the page behind it', async () => {
    const testEnv = makeTestEnv();
    for (const [email, days, serving] of [['inside@example.com', 13, true], ['beyond@example.com', 15, false]]) {
      const account = await seedAccount({ email, testEnv });
      await seedEntitlement({
        accountId: account.accountId,
        service: 'spb_hosted',
        status: 'past_due',
        currentPeriodEnd: Math.floor(Date.now() / 1000) - days * 86400,
      });
      const session = await seedSession(account.accountId, { testEnv });
      const row = extractCatalogRow(await (await worker.fetch(catalogRequest(session.cookie), testEnv)).text(), '/services/backup');
      expect(row.includes('class="pill on"')).toBe(serving);
      const page = await (await worker.fetch(new Request('https://services.solstone.app/services/backup', {
        headers: { Cookie: session.cookie },
      }), testEnv)).text();
      expect(page.includes('covered</span> encrypted backup')).toBe(serving);
      expect(page).not.toContain('your encrypted backup is on');
      expect(page.includes('not covered')).toBe(!serving);
      expect(page).toContain("your last payment didn't go through");
      expect(page).toContain('action="/services/backup/portal"');
    }
  });

  it('renders the sign-in form at /?signin', async () => {
    const response = await worker.fetch(new Request('https://services.solstone.app/?signin'), makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('action="/signin/start"');
  });
});

function catalogRequest(cookie) {
  return new Request('https://services.solstone.app/', {
    headers: { Cookie: cookie },
  });
}

function extractCatalogRow(html, href) {
  const escapedHref = href.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const match = html.match(new RegExp(`<a class="row" href="${escapedHref}"[\\s\\S]*?<\\/a>`));
  expect(match, `catalog row ${href}`).not.toBeNull();
  return match?.[0] || '';
}
