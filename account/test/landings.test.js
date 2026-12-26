import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { makeTestEnv, resetDb, rowCount, seedAccount, seedEntitlement, seedSession, stripScripts } from './helpers.js';

describe('service landing pages', () => {
  beforeEach(async () => {
    await resetDb();
  });

  it('renders the private network landing page', async () => {
    const response = await get('/private-network', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>private network</h1>');
    expect(body).toContain('<p class="hero-tag">your private network</p>');
    expect(body).toContain('you never have to pay us');
    expect(body).toMatch(/href="\/\?next=[^"]+next_sig=/);
  });

  it('renders the backup landing page', async () => {
    const response = await get('/backup', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>encrypted backup</h1>');
    expect(body).toContain('keep an encrypted copy of your journal somewhere safe');
    expect(body).toContain('href="/services/backup">sign in</a>');
    expect(body).toContain('$48');
    expect(body).not.toContain('US$');
  });

  it('says US dollars in a translated price', async () => {
    const env = makeTestEnv();
    expect(await (await get('/backup?lang=pt-BR', env)).text()).toContain('<div class="big">US$\u00a048 ');
    expect(await (await get('/backup?lang=de', env)).text()).toContain('<div class="big">US$48 ');
  });

  it('renders the solstone.me landing page', async () => {
    const response = await get('/solstone-me', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>solstone.me</h1>');
    expect(body).toContain('an address on the internet for your journal, so an agent you already use can read from it');
    expect(body).not.toMatch(/public record/i);
    expect(body).toContain('href="/services/solstone-me">sign in</a>');
    expect(body).not.toContain('per journal');
    expect(body).toContain('$5');
    expect(body).not.toMatch(/\$[0-9.]+\s*\/\s*month/);
    expect(body).toContain('you never have to pay us');
    expect(body).toContain('href="/terms"');
  });

  it('404s the solstone.me landing page before the price exists', async () => {
    const testEnv = makeTestEnv({ STRIPE_PRICE_SME_ANNUAL: undefined });
    testEnv.STRIPE_PRICE_SME_ANNUAL = '';
    const response = await get('/solstone-me', testEnv);

    expect(response.status).toBe(404);
  });

  it('renders the notifications landing page without a CTA button', async () => {
    const response = await get('/notifications', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>notifications</h1>');
    expect(body).toContain('<p class="hero-tag">built in</p>');
    expect(body).toContain('turn on notifications on each device you want to hear from.');
    expect(body).not.toMatch(/class="btn/);
  });

  it('renders the confidential processing landing page without a CTA button', async () => {
    const response = await get('/confidential-processing', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>confidential processing</h1>');
    expect(body).toContain('no content is retained · no human reviews it · nothing is used to train');
    expect(body).toContain('think off your device on confidential hardware sol pbc runs. the service retains no prompt or response content.');
    expect(body).toContain('href="/confidential-processing/data"');
    expect(body).toContain("sol pbc's own model");
    expect(body).toContain("a model sol pbc runs itself, with no third-party AI provider in the path. it runs on confidential GPUs in Microsoft Azure that sol pbc operates, where the hardware boundary keeps the cloud host excluded from what's processed.");
    expect(body).toContain('your journal does the checking');
    expect(body).toContain("your journal must verify the service before anything is sent. if it can't verify, it doesn't send.");
    expect(body).toContain('<span class="tag free">available to approved scouts</span>');
    expect(body).toContain('confidential processing is available to approved scouts. enable it from the journal after approval.');
    expect(body).not.toMatch(/class="btn/);
    expect(body).not.toContain('$');
    expect(body).not.toContain('sealed');
    expect(body).not.toContain("verifies that seal");
    expect(body).not.toContain('checks the hardware before it sends');
    expect(body).not.toContain('never sees');
  });

  it('renders enabled confidential processing management without billing controls', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    await seedEntitlement({
      accountId: account.accountId,
      service: 'spp_hosted',
      status: 'active',
      source: 'comp',
    });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await get('/confidential-processing', testEnv, { Cookie: session.cookie });
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    expect(body).toContain('confidential processing is available to this sign-in');
    expect(body).toContain('available to enable from your journal');
    expect(body).not.toContain('confidential processing is on for this journal');
    expect(body).not.toContain('enabled for your journal');
    expect(body).toContain('the "transcribe audio on the service" switch lives in the journal\'s thinking app.');
    expect(body).not.toContain('verifies the engine');
    expect(body).not.toContain('$');
    expect(body).not.toContain('never sees');
    expect(body).not.toMatch(/class="btn/);
    await expect(rowCount('spp_bindings')).resolves.toBe(0);
  });

  it('renders confidential-processing eligibility for a sign-in without availability', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });

    const response = await get('/confidential-processing', testEnv, { Cookie: session.cookie });
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('confidential processing is not available to this sign-in');
    expect(body).toContain('confidential processing is available to approved scouts. this sign-in is not currently approved.');
    expect(body).toContain('href="/scout">scout</a> to request access.');
    expect(body).toContain('href="/scout">request scout access</a>');
    const copyOnly = stripScripts(body);
    expect(copyOnly).not.toContain("isn't open yet");
    expect(copyOnly).not.toContain('early access');
  });

  it('keeps the public confidential processing catalog row free of pricing and forbidden claims', async () => {
    const response = await get('/', makeTestEnv());
    const body = await response.text();
    const match = body.match(/<a class="row" href="\/confidential-processing"[\s\S]*?<\/a>/);

    expect(match).not.toBeNull();
    const row = match?.[0] || '';
    expect(row).not.toContain('$');
    expect(row).not.toContain('never sees');
  });

  it('renders the public scout landing page when signed out', async () => {
    const response = await get('/scout', makeTestEnv());
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('<h1>scout</h1>');
    expect(body).toContain('scout is the tester program. approved scouts can enable confidential processing from the journal and share feedback that helps shape solstone.');
    expect(body).toContain('confidential processing is available to approved scouts. enable it from the journal after approval.');
    expect(body).toContain('your journal does the checking');
    expect(body).toContain("your journal must verify the service before anything is sent. if it can't verify, it doesn't send.");
    expect(body).toContain('free <span class="price"><span class="per">· tester program</span></span>');
    expect(body).toMatch(/<a class="btn primary" href="\/\?next=[^"]+next_sig=[^"]+">request scout<\/a>/);
    expect(body).toContain('confidential processing: no content is retained · no human reviews it · nothing is used to train. your journal must verify the service before anything is sent.');
    expect(body.match(/class="beat"/g) || []).toHaveLength(4);
    const beatTitles = [
      'confidential processing',
      'your journal does the checking',
      'privacy',
      'help shape solstone',
    ];
    const beatTitlePositions = beatTitles.map((title) => body.indexOf(`<p class="bt">${title}</p>`));
    expect(beatTitlePositions.every((position) => position >= 0)).toBe(true);
    expect(beatTitlePositions).toEqual([...beatTitlePositions].sort((a, b) => a - b));
    const scoutCopyOnly = stripScripts(body);
    for (const phrase of ['Gemini', 'key', 'never sees', 'never hears']) {
      expect(scoutCopyOnly).not.toContain(phrase);
    }
    expect(scoutCopyOnly).not.toContain('invite-only');
    expect(scoutCopyOnly).not.toContain('alpha');
  });

  it.each(['/backup', '/solstone-me', '/notifications'])('preserves the signed-in identity on %s', async path => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv, email: 'menu@example.com' });
    const session = await seedSession(account.accountId, { testEnv });
    const response = await get(path, testEnv, { Cookie: session.cookie });
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    const body = await response.text();
    expect(body).toContain('menu@example.com');
    expect(body).not.toContain('sign in to enable');
  });

  it('renders the scout management page when signed in', async () => {
    const testEnv = makeTestEnv();
    const account = await seedAccount({ testEnv });
    const session = await seedSession(account.accountId, { testEnv });
    const response = await get('/scout', testEnv, { Cookie: session.cookie });
    const body = await response.text();

    expect(response.status).toBe(200);
    expect(body).toContain('href="https://solstone.app/releases"');
    expect(body).toContain('share feedback');
    expect(body).not.toContain('scout is the tester program.');
  });
});

function get(path, env, headers = {}) {
  return worker.fetch(new Request(`https://services.solstone.app${path}`, { headers }), env);
}
