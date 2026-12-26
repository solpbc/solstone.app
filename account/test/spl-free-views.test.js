import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import {
  fetchWithCtx,
  makeTestEnv,
  resetDb,
  seedAccount,
  seedEntitlement,
  seedSession,
} from './helpers.js';

const VALID_NONCE = 'F'.repeat(52);
const INSTANCE_ID = '33333333-3333-3333-3333-333333333333';

async function callWorker(request, testEnv) {
  const { response } = await fetchWithCtx(worker, request, testEnv);
  return response;
}

describe('Private network free built-in portal views (SPL_SALES_RETIRED)', () => {
  beforeEach(async () => {
    await resetDb();
  });

  it('stays dark when SPL_SALES_RETIRED is unset', async () => {
    const darkEnv = makeTestEnv();
    const catalog = await callWorker(new Request('https://services.solstone.app/'), darkEnv);
    expect(catalog.status).toBe(200);
    const catalogHtml = await catalog.text();
    expect(catalogHtml).toContain('href="/private-network"');
    expect(catalogHtml).toContain('class="price">$20');

    const landing = await callWorker(new Request('https://services.solstone.app/private-network'), darkEnv);
    expect(landing.status).toBe(200);
    const landingHtml = await landing.text();
    expect(landingHtml).toContain('class="pricecard"');
    expect(landingHtml).not.toContain('data-spl-state="free-builtin"');
  });

  it('renders built-in catalog rows and free landing pages without checkout when SPL_SALES_RETIRED="true"', async () => {
    const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true' });

    // Signed-out catalog omits $20 price and keeps other paid services intact.
    const catalogOut = await callWorker(new Request('https://services.solstone.app/'), retiredEnv);
    expect(catalogOut.status).toBe(200);
    const catalogOutHtml = await catalogOut.text();
    expect(catalogOutHtml).toContain('href="/private-network"');
    expect(catalogOutHtml).not.toContain('class="price">$20');
    expect(catalogOutHtml).toContain('class="price">$48');

    // Signed-out /private-network renders built-in state without pricecard or sign-in checkout CTA.
    const landingOut = await callWorker(new Request('https://services.solstone.app/private-network'), retiredEnv);
    expect(landingOut.status).toBe(200);
    const landingOutHtml = await landingOut.text();
    expect(landingOutHtml).toContain('data-spl-state="free-builtin"');
    expect(landingOutHtml).not.toContain('class="pricecard"');
    expect(landingOutHtml).not.toContain('/billing/checkout');
    expect(landingOutHtml).toContain('https://solpbc.org/privacy#private-network');

    // Signed-in un-entitled owner gets built-in view on / and /private-network (incl. ?checkout=retired).
    const account = await seedAccount({ email: 'owner-free@example.com', testEnv: retiredEnv });
    const { cookie } = await seedSession(account.accountId, { testEnv: retiredEnv });

    const catalogIn = await callWorker(
      new Request('https://services.solstone.app/', { headers: { Cookie: cookie } }),
      retiredEnv
    );
    expect(catalogIn.status).toBe(200);
    const catalogInHtml = await catalogIn.text();
    expect(catalogInHtml).toContain('class="tag builtin"');

    const splRetiredPage = await callWorker(
      new Request('https://services.solstone.app/private-network?checkout=retired', { headers: { Cookie: cookie } }),
      retiredEnv
    );
    expect(splRetiredPage.status).toBe(200);
    const splRetiredHtml = await splRetiredPage.text();
    expect(splRetiredHtml).toContain('data-spl-state="free-builtin"');
    expect(splRetiredHtml).toContain('class="notice"');
    expect(splRetiredHtml).not.toContain('/billing/checkout');
  });

  it('keeps active Stripe subscribers on their billing management view and renders the retired update screen on /enable/spl', async () => {
    const retiredEnv = makeTestEnv({ SPL_SALES_RETIRED: 'true' });

    // Active paid subscriber still sees Stripe billing management controls.
    const paid = await seedAccount({ email: 'paid-owner@example.com', testEnv: retiredEnv });
    const { cookie: paidCookie } = await seedSession(paid.accountId, { testEnv: retiredEnv });
    await seedEntitlement({
      accountId: paid.accountId,
      status: 'active',
      source: 'stripe',
      sourceRef: 'sub_active_paid',
      currentPeriodEnd: Math.floor(Date.now() / 1000) + 86400 * 120,
    });
    const paidPage = await callWorker(
      new Request('https://services.solstone.app/private-network', { headers: { Cookie: paidCookie } }),
      retiredEnv
    );
    expect(paidPage.status).toBe(200);
    const paidHtml = await paidPage.text();
    expect(paidHtml).toContain('/billing/portal');
    expect(paidHtml).toContain('data-spl-state="free-builtin"');

    for (const outcome of ['done', 'done_unsent']) {
      const receipt = await callWorker(new Request('https://services.solstone.app/private-network?withdrawal=' + outcome, { headers: { Cookie: paidCookie } }), retiredEnv);
      expect(await receipt.text()).not.toContain('private network subscription has stopped');
    }

    // Un-entitled older journal hitting /enable/spl gets 410 with the dedicated update card.
    const older = await seedAccount({ email: 'older-journal@example.com', testEnv: retiredEnv });
    const { cookie: olderCookie } = await seedSession(older.accountId, { testEnv: retiredEnv });
    const enableRes = await callWorker(
      new Request(`https://services.solstone.app/enable/spl?nonce=${VALID_NONCE}&instance=${INSTANCE_ID}`, {
        headers: { Cookie: olderCookie },
      }),
      retiredEnv
    );
    expect(enableRes.status).toBe(410);
    const enableHtml = await enableRes.text();
    expect(enableHtml).toContain('data-enable-state="retired"');
    expect(enableHtml).toContain('data-notice="journal-update"');
    expect(enableHtml).toContain('href="/"');
    expect(enableHtml).not.toContain('/billing/checkout');
  });
});
