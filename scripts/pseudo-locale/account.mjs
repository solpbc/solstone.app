import { join } from 'node:path';
import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';
import {
  buildAllowlist,
  buildCatalogModuleSource,
  findUnbracketedDefects,
  scanHtml,
  transformCatalogFtl,
} from './transform.mjs';

const EXPECTED_SCENARIO_COUNT = 87;

export async function runAccountPseudoLocale(repoRoot, { markLegal = true } = {}) {
  const accCatalogUrl = pathToFileURL(join(repoRoot, 'i18n/generated/esm/account/catalogs.mjs')).href;
  const rawCatalogMod = await import(`${accCatalogUrl}?raw_probe=1`);
  const transformed = transformCatalogFtl(rawCatalogMod.CATALOGS['en-US'], repoRoot, { markLegal });
  const pseudoModuleSource = buildCatalogModuleSource(transformed.pseudoFtl);

  let activeSource = pseudoModuleSource;
  if (!globalThis.__solstonePseudoAccountHooked) {
    globalThis.__solstonePseudoAccountHooked = true;
    globalThis.__solstonePseudoAccountSource = () => activeSource;
    registerHooks({
      load(url, context, nextLoad) {
        if (url === accCatalogUrl) {
          return { format: 'module', source: globalThis.__solstonePseudoAccountSource(), shortCircuit: true };
        }
        return nextLoad(url, context);
      },
    });
  } else {
    globalThis.__solstonePseudoAccountSource = () => activeSource;
  }

  const htmlMod = await import(pathToFileURL(join(repoRoot, 'account/src/html.js')).href);
  const supportHtmlMod = await import(pathToFileURL(join(repoRoot, 'account/src/support-html.js')).href);
  const emailMod = await import(pathToFileURL(join(repoRoot, 'account/src/email.js')).href);
  const inventoryMod = await import(pathToFileURL(join(repoRoot, 'account/src/owner-data-inventory.js')).href);
  const exportComposeMod = await import(pathToFileURL(join(repoRoot, 'account/src/owner-export-compose.js')).href);
  const rulesWordsMod = await import(pathToFileURL(join(repoRoot, 'account/src/rules-words.js')).href);
  const withdrawalRulesMod = await import(pathToFileURL(join(repoRoot, 'account/src/withdrawal-rules.js')).href);
  const accountI18n = await import(pathToFileURL(join(repoRoot, 'i18n/account.mjs')).href);

  // Scoped allowlist for intentionally English-only contract paths (Terms, cancel, withdrawal, shared v5).
  const contractExtras = [
    ...Object.values(rulesWordsMod.KEY_FACTS_SHARED_LINES || {}),
    rulesWordsMod.KEY_FACTS_PAGE_HEADING || '',
    // Held for legal review (English-only contract strings in html.js CANCEL_WORDS):
    'already set to end on',
    "its details didn't load. reload to try again.",
    'withdraw from contract here',
    'cancel contracts here',
    'terms of service',
    'privacy policy',
    'encrypted backup',
    'confidential processing',
    'year',
    'month',
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  const allowlist = buildAllowlist(transformed.protectedLiterals, [], [
    // Intentional decrypt-failure marker (pinned by account/test/settings-data.test.js).
    '<decrypt failed>',
    'FixtureOwner',
    'FixtureDevice',
    'FixtureJournal',
    'FixtureSubject',
    'FixtureMessage',
    'FixtureSummary',
    'FixtureReason',
    'FixtureTicket',
    'FixturePlan',
    'fixture-alpha',
    'fixture-beta',
    'fixture-alpha.example',
    'fixture.solstone.me',
    'fixture@example.invalid',
    'afoot·unfixed',
    'solstone-backup',
    'backup.sqlite',
    'solstone-owner-export.json',
    'Stripe',
    'Cloudflare',
    'Apple',
    'Google',
    'YubiKey',
    'iPhone',
    'iPad',
    'Mac',
    'Linux',
    'Windows',
    'Safari',
    'Chrome',
    'Firefox',
    'Edge',
  ]);

  const contractAllowlist = buildAllowlist(
    transformed.protectedLiterals,
    [],
    [...allowlist.phrases, ...contractExtras],
  );

  const menu = {
    email: 'fixture@example.invalid',
    initial: 'F',
    lastSigninAt: Date.UTC(2026, 11, 19, 12, 0, 0),
    nowMs: Date.UTC(2026, 11, 20, 12, 0, 0),
    csrf: 'fixture-csrf',
  };
  const baseDateSec = Math.floor(Date.UTC(2027, 5, 1, 0, 0, 0) / 1000);
  const nowMs = Date.UTC(2026, 11, 20, 12, 0, 0);
  const instanceA = '11111111-1111-4111-8111-111111111111';
  const instanceB = '22222222-2222-4111-8111-222222222222';
  const nonceA = '2'.repeat(52);
  const samplePlan = { interval: 'year', unitAmount: 4800, currency: 'usd', label: 'FixturePlan' };
  const sampleSppPlan = { interval: 'year', unitAmount: 9600, currency: 'usd', label: 'FixturePlan' };
  const sampleSmePlan = { interval: 'year', unitAmount: 500, currency: 'usd', label: 'FixturePlan' };

  const scenarios = [];
  const add = (name, html, { contractScoped = false, skipPre = false, captureKey = null } = {}) => {
    scenarios.push({ name, html, contractScoped, skipPre, captureKey });
  };

  // --- Public / signed-out views ---
  add('landing', htmlMod.renderLanding('fixture-site-key', 'fixture-csrf', {}), { captureKey: 'account:/' });
  add('landing-signin-resume', htmlMod.renderLanding('fixture-site-key', 'fixture-csrf', { next: '/support', nextSig: 'sig123' }));
  add('verify-normal', htmlMod.renderVerify({ email: 'fixture@example.invalid', csrf: 'fixture-csrf' }));
  add('verify-error', htmlMod.renderVerify({ email: 'fixture@example.invalid', error: htmlMod.verifyError(), csrf: 'fixture-csrf' }));
  add('verify-reclaim', htmlMod.renderVerify({ reclaim: true, email: 'fixture@example.invalid', csrf: 'fixture-csrf' }));
  add('error-link', htmlMod.renderError());
  add('error-server-500', htmlMod.renderServerError());
  add('forbidden-403', htmlMod.renderForbidden());
  add('not-found-404', htmlMod.renderNotFound());
  add('goodbye', htmlMod.renderGoodbye());
  add('terms', htmlMod.renderServicesTerms(), { contractScoped: true, captureKey: 'account:/terms' });
  add('private-network-public-retired', htmlMod.renderPrivateNetworkLanding({ splRetired: true }));
  add('private-network-public-paid', htmlMod.renderPrivateNetworkLanding({ splRetired: false }));
  add('backup-public', htmlMod.renderBackupLanding());
  add('notifications-public', htmlMod.renderNotificationsLanding());
  add('spp-public-onsale', htmlMod.renderConfidentialProcessingLanding({ onSale: true }));
  add('spp-public-scout', htmlMod.renderConfidentialProcessingLanding({ onSale: false }));
  add('spp-data', htmlMod.renderConfidentialProcessingData());
  add('sme-public', htmlMod.renderSmeLanding());
  add('scout-public-onsale', htmlMod.renderScoutLanding({ sppOnSale: true }));
  add('scout-public-presale', htmlMod.renderScoutLanding({ sppOnSale: false }));
  add('catalog-public', htmlMod.renderServicesCatalog({ signedIn: false, splRetired: true, sppOnSale: true, smeOnSale: true }));

  // --- Signed-in catalog & service pages ---
  add('catalog-signedin-active', htmlMod.renderServicesCatalog({
    signedIn: true, welcome: true, menu, networkActive: true, backupActive: true, sppActive: true, smeOnSale: true, smeActive: true, sppOnSale: true, splRetired: true,
  }), { captureKey: 'account:/catalog-signedin' });
  add('catalog-signedin-decrypt-fail', htmlMod.renderServicesCatalog({
    signedIn: true, menu: { ...menu, email: '', initial: '?' }, splRetired: true, sppOnSale: true, smeOnSale: true,
  }));
  add('spl-signedin-retired-paid', htmlMod.renderServicesSpl({
    entitlement: { status: 'active', current_period_end: baseDateSec, source: 'stripe', cancel_at_period_end: 0 },
    plan: { interval: 'year', unitAmount: 2000, currency: 'usd' },
    csrf: 'fixture-csrf', menu, splRetired: true,
  }), { captureKey: 'account:/private-network' });
  add('spl-signedin-paid-past-due', htmlMod.renderServicesSpl({
    entitlement: { status: 'past_due', current_period_end: baseDateSec, source: 'stripe' },
    plan: { interval: 'month', unitAmount: 249, currency: 'usd' },
    csrf: 'fixture-csrf', menu, splRetired: false,
  }));
  add('spb-signedin-active', htmlMod.renderServicesSpb({
    entitlement: { status: 'active', current_period_end: baseDateSec, source: 'stripe', cancel_at_period_end: 0 },
    plan: samplePlan,
    backups: [{ instance_id: instanceA, mark: 'afoot·unfixed', createdAt: nowMs - 86400000, bytes: 1024 * 1024 * 12, state: 'active' }],
    receipts: [],
    csrf: 'fixture-csrf', menu,
  }), { captureKey: 'account:/services/backup' });
  add('spb-signedin-list-error', htmlMod.renderServicesSpb({
    entitlement: { status: 'lapsed', current_period_end: baseDateSec - 86400, source: 'stripe' },
    backups: [], receipts: [], listLoadError: true, restoreIntent: true, csrf: 'fixture-csrf', menu,
  }));
  add('backup-erase-none', htmlMod.renderBackupErasePage({
    menu, csrf: 'fixture-csrf', backup: { instanceId: instanceA, label: 'afoot·unfixed', createdAt: nowMs - 86400000 },
    proofMode: 'none', billingNote: 'paidOne',
  }), { captureKey: 'account:/services/backup/erase' });
  add('backup-erase-both', htmlMod.renderBackupErasePage({
    menu, csrf: 'fixture-csrf', backup: { instanceId: instanceA, label: 'afoot·unfixed', createdAt: nowMs - 86400000 },
    proofMode: 'both', startedTime: '2026-12-01', billingNote: 'compOne',
  }));
  add('backup-erase-passkey-only', htmlMod.renderBackupErasePage({
    menu, csrf: 'fixture-csrf', backup: { instanceId: instanceA, label: 'afoot·unfixed', createdAt: nowMs - 86400000 },
    proofMode: 'passkeyOnly', startedTime: '', billingNote: 'lapsedOne',
  }));
  add('backup-erase-status-erasing', htmlMod.renderBackupEraseStatusPage({
    menu, entitlement: { status: 'active', source: 'stripe' }, remainingActiveBackups: 1,
    receipt: { instanceId: instanceA, requestedAt: nowMs - 60000, method: 'passkey', verifiedAt: null },
  }));
  add('backup-erase-status-verified', htmlMod.renderBackupEraseStatusPage({
    menu, entitlement: { status: 'active', source: 'comp' }, remainingActiveBackups: 1,
    receipt: { instanceId: instanceA, requestedAt: nowMs - 3600000, method: 'recovery_key', verifiedAt: nowMs - 60000 },
  }));
  add('backup-reclaim-signin', htmlMod.renderBackupReclaimPage({ state: 'signin', csrf: 'fixture-csrf', turnstileSiteKey: 'fixture-key' }));
  add('backup-reclaim-list', htmlMod.renderBackupReclaimPage({
    state: 'list', csrf: 'fixture-csrf',
    backups: [{ id: 'fixture-backup-1', instance_id: instanceA, mark: 'afoot·unfixed', lastWriteAt: nowMs - 3600000, purgeAt: nowMs + 86400000 * 10 }],
  }));
  add('backup-reclaim-empty', htmlMod.renderBackupReclaimPage({ state: 'list', backups: [], csrf: 'fixture-csrf' }));
  add('backup-reclaim-unavailable', htmlMod.renderBackupReclaimPage({ state: 'unavailable' }));
  add('spp-signedin-active', htmlMod.renderServicesSpp({
    entitlement: { status: 'active', current_period_end: baseDateSec, source: 'stripe' },
    plan: sampleSppPlan, onSale: true,
    journals: [{ instance_id: instanceA, created_at: nowMs - 86400000, last_seen_at: nowMs - 3600000 }],
    csrf: 'fixture-csrf', menu,
  }), { captureKey: 'account:/confidential-processing' });
  add('spp-signedin-unsubscribed', htmlMod.renderServicesSpp({
    entitlement: null, onSale: true, journals: [], csrf: 'fixture-csrf', menu,
  }));
  add('sme-signedin-active', htmlMod.renderServicesSme({
    entitlement: { status: 'active', current_period_end: baseDateSec, source: 'stripe' },
    plan: sampleSmePlan,
    journals: [{ instance_id: instanceA, hostname: 'fixture.solstone.me', created_at: nowMs - 86400000 }],
    journalUpdateNotice: true,
    csrf: 'fixture-csrf', menu,
  }), { captureKey: 'account:/solstone-me' });
  add('scout-none', htmlMod.renderServicesScout({ application: null, nowMs, menu, sppOnSale: true }));
  add('scout-pending', htmlMod.renderServicesScout({ application: { status: 'pending', applied_at: nowMs - 3600000 }, nowMs, menu, sppOnSale: true }));
  add('scout-approved-unacked', htmlMod.renderServicesScout({ application: { status: 'approved', data_acked_at: null }, nowMs, menu, sppOnSale: true }));
  add('scout-approved-acked', htmlMod.renderServicesScout({ application: { status: 'approved', data_acked_at: nowMs - 1000 }, nowMs, menu, sppOnSale: true, flash: { apply: 'acked' } }));
  add('scout-revoked', htmlMod.renderServicesScout({ application: { status: 'revoked' }, nowMs, menu, sppOnSale: true }));
  add('billing-empty', htmlMod.renderBilling({ entries: [], hasCustomer: false, csrf: 'fixture-csrf', menu }));
  add('billing-mixed', htmlMod.renderBilling({
    entries: [
      { service: 'spb_hosted', href: '/services/backup', name: accountI18n.t('account.services.encryptedbackup'), entitlement: { status: 'active', current_period_end: baseDateSec }, state: 'renews', plan: samplePlan, cancelOffered: true, cancelContract: '/billing/cancel-contract' },
      { service: 'spp_hosted', href: '/confidential-processing', name: accountI18n.t('account.services.confidentialprocessing'), entitlement: { status: 'past_due', current_period_end: baseDateSec }, state: 'past_due', plan: sampleSppPlan },
      { service: 'sme_hosted', href: '/services/solstone-me', name: 'solstone.me', entitlement: { status: 'active', source: 'comp' }, state: 'scout', plan: null },
    ],
    hasCustomer: true, csrf: 'fixture-csrf', menu, nowSeconds: Math.floor(nowMs / 1000),
  }), { captureKey: 'account:/billing' });
  add('billing-return-success', htmlMod.renderBillingReturn({ status: 'success', menu, splRetired: false }));
  add('billing-return-cancel', htmlMod.renderBillingReturn({ status: 'cancel', menu, splRetired: false }));
  add('billing-return-retired-success', htmlMod.renderBillingReturn({ status: 'success', menu, splRetired: true }));
  add('billing-return-retired-cancel', htmlMod.renderBillingReturn({ status: 'cancel', menu, splRetired: true }));

  // --- /enable/* turn-on & restore flows ---
  add('enable-scout', htmlMod.renderEnableScout());
  add('enable-spl-consent', htmlMod.renderEnableSplConsent({ csrf: 'fixture-csrf', nonce: nonceA, instance: instanceA }));
  add('enable-spl-done', htmlMod.renderEnableSplDone());
  add('enable-spl-needs-sub', htmlMod.renderEnableSplNeedsSubscription());
  add('enable-spl-retired', htmlMod.renderEnableSplRetired());
  add('enable-spl-error', htmlMod.renderEnableSplError());
  add('enable-spl-error-409', htmlMod.renderEnableSplError({ reason: 'conflict' }));
  add('enable-spl-error-503', htmlMod.renderEnableSplError({ reason: 'unavailable' }));
  add('enable-spb-consent', htmlMod.renderEnableSpbConsent({ csrf: 'fixture-csrf', nonce: nonceA, instance: instanceA }));
  add('enable-spb-done', htmlMod.renderEnableSpbDone());
  add('enable-spb-restore-done', htmlMod.renderEnableSpbRestoreDone());
  add('enable-spb-needs-sub', htmlMod.renderEnableSpbNeedsSubscription());
  add('enable-spb-error', htmlMod.renderEnableSpbError());
  add('enable-spb-restore-consent', htmlMod.renderEnableSpbRestoreConsent({
    csrf: 'fixture-csrf', nonce: nonceA, error: true,
    candidates: [
      { instanceId: instanceA, mark: 'afoot·unfixed', lastWriteAt: nowMs - 3600000 },
      { instanceId: instanceB, mark: 'afoot·unfixed', lastWriteAt: nowMs - 7200000 },
    ],
  }));
  add('enable-spb-restore-none', htmlMod.renderEnableSpbRestoreNoHostedBackup());
  add('enable-spb-restore-expired', htmlMod.renderEnableSpbRestoreExpired({ date: '2026-12-01' }));
  add('enable-spb-restore-needs-sub', htmlMod.renderEnableSpbRestoreNeedsSubscription());
  add('enable-spb-restore-update', htmlMod.renderEnableSpbRestoreUpdate());
  add('enable-spp-consent-onsale', htmlMod.renderEnableSppConsent({ csrf: 'fixture-csrf', nonce: nonceA, instance: instanceA, onSale: true }), { captureKey: 'account:/enable/spp' });
  add('enable-spp-approval', htmlMod.renderEnableSppApprovalRequired());
  add('enable-spp-needs-sub', htmlMod.renderEnableSppNeedsSubscription());
  add('enable-spp-journal-limit', htmlMod.renderEnableSppJournalLimit());
  add('enable-spp-done', htmlMod.renderEnableSppDone());
  add('enable-spp-error', htmlMod.renderEnableSppError());
  add('enable-sme-consent', htmlMod.renderEnableSmeConsent({ csrf: 'fixture-csrf', nonce: nonceA, instance: instanceA, shared: false }), { captureKey: 'account:/enable/solstone-me' });
  add('enable-sme-consent-shared', htmlMod.renderEnableSmeConsent({ csrf: 'fixture-csrf', nonce: nonceA, instance: instanceA, shared: true }), { contractScoped: true });
  add('enable-sme-needs-sub', htmlMod.renderEnableSmeNeedsSubscription());
  add('enable-sme-done', htmlMod.renderEnableSmeDone());
  add('enable-sme-error', htmlMod.renderEnableSmeError());

  // --- Sign-in, emails, passkeys, sessions, credential-change ---
  add('signin-sessions', htmlMod.renderSignInSessions({
    rows: [{ id_hash: 'cur', is_current: true, label: 'FixtureDevice', created_at: nowMs - 7200000, last_seen_at: nowMs - 60000 }],
    currentIdHash: 'cur', now: nowMs, menu,
  }));
  add('signin-passkeys', htmlMod.renderSignInPasskeys({
    rows: [{ id: 'pk1', label: 'FixtureDevice', created_at: nowMs - 86400000, last_used_at: nowMs - 3600000 }],
    enrollJsIncluded: true, menu,
  }));
  add('signin-emails-decrypt-fail', htmlMod.renderSignInEmails({
    rows: [
      { id: 'e1', address: 'fixture@example.invalid', encodedAddress: 'fixture%40example.invalid', badge: 'primary' },
      { id: 'e2', address: '<decrypt failed>', encodedAddress: '%3Cdecrypt%20failed%3E', badge: 'unverified' },
    ],
    menu,
  }), { captureKey: 'account:/sign-in/emails' });
  add('credential-change-proof', htmlMod.renderCredentialChangeProofPage({ menu, next: '/sign-in/passkeys' }));

  // --- Transparency & export ---
  const inventory = inventoryMod.ownerDataInventory();
  const sampleClasses = inventory.map((entry) => {
    let rows = [];
    if (entry.name === 'entitlements') {
      rows = [{ service: 'spb_hosted', status: 'past_due', source: 'stripe', current_period_end: baseDateSec }];
    } else if (entry.name === 'scout_lifecycle_events') {
      rows = [{ action: 'approve', from_status: 'pending', to_status: 'approved', reason_code: 'fixture_reason', at: nowMs }];
    } else if (entry.name === 'subscription_cancellations') {
      rows = [{ subscription_ref: 'sub_fixture', issued_at: nowMs, cause: false, ends_today: false, ends_at: baseDateSec * 1000, at_period_end: true, refund_amount: 4800, refund_months: 6, submitted_at: nowMs, failure_alerted_at: null, stuck_alerted_at: null }];
    } else if (entry.name === 'pds_handles') {
      rows = [{ handle: 'fixture.solstone.me', state: 'active', did: 'did:plc:fixture123456', skeleton: 'fixture', policy_version: 'v1', expires_at: nowMs + 86400000 }];
    } else if (entry.name === 'spb_erasures') {
      rows = [{ id: 'er-1', instance_id: instanceA, method: 'passkey', outcome: 'verified', verified_at: null }];
    } else if (entry.name === 'spb_mint_audit') {
      rows = [{ instance_id: instanceA, scope: 'operated', outcome: 'mint_ok', at: nowMs }];
    }
    return { name: entry.name, description: entry.description, rows, truncated: false };
  });
  const descriptions = Object.fromEntries(inventory.map((e) => [e.name, e.description]));
  add('transparency-signed-out', htmlMod.renderTransparency({ signedIn: false }));
  add('transparency-populated', htmlMod.renderTransparency({
    signedIn: true, accountId: 'fixture-account-id', accountCreatedAt: nowMs - 86400000 * 30, lastSigninAt: nowMs - 3600000,
    emails: [
      { address: 'fixture@example.invalid', isPrimary: true, verifiedAt: nowMs - 86400000 * 29, createdAt: nowMs - 86400000 * 30 },
      { address: '<decrypt failed>', isPrimary: false, verifiedAt: null, createdAt: nowMs - 86400000 },
    ],
    passkeys: [{ label: 'FixtureDevice', createdAt: nowMs - 86400000 * 10, lastUsedAt: nowMs - 3600000 }],
    sessions: [{ createdAt: nowMs - 3600000, lastSeenAt: nowMs - 60000, ipLabel: '<decrypt failed>', label: 'FixtureDevice', isCurrent: true }],
    menu, exportEnabled: true, smeOnSale: true,
    records: { classes: sampleClasses, failed: ['renewal_notices'], descriptions },
    relay: { ok: false, reason: 'unavailable' },
  }), { captureKey: 'account:/transparency' });
  add('export-page', htmlMod.renderExportPage({ menu }));
  add('export-proof', htmlMod.renderExportProofPage({ menu }));

  // Check owner-export-compose reason mapping (specifically oversize)
  const exportDoc = exportComposeMod.composeOwnerExportDocument({
    local: { ok: true, classes: [] },
    relay: { ok: false, reason: 'oversize' },
    support: { ok: true, requests: [] },
  });
  const exportFindings = [];
  for (const issue of findUnbracketedDefects(exportDoc.legs?.relay?.reason?.description || '', allowlist)) {
    exportFindings.push({ route: 'account:export-compose[oversize]', surface: 'json', ...issue });
  }

  // --- Closure / deletion ---
  add('deletion-page', htmlMod.renderDeletionPage({ menu, rulesOn: true }));
  add('deletion-proof', htmlMod.renderDeletionProofPage({ menu, purpose: 'delete' }));
  add('deletion-review', htmlMod.renderDeletionReviewPage({
    menu, hasHandle: true,
    schedule: [
      { instanceId: instanceA, mark: 'afoot·unfixed', outcome: 'keep_30_days', untilMs: nowMs + 86400000 * 30 },
      { instanceId: instanceB, mark: 'afoot·unfixed', outcome: 'erase_at_close' },
    ],
  }), { captureKey: 'account:/account/delete/review' });
  add('deletion-cancel', htmlMod.renderDeletionCancelPage({
    menu, phase: 'frozen', exportEnabled: true, deadline: '2026-12-23', schedule: [],
  }));
  add('deletion-status', htmlMod.renderDeletionStatus({ canCancel: true, deadline: '2026-12-23', schedule: [] }));
  add('deletion-unavailable', htmlMod.renderDeletionUnavailablePage({ menu }));

  // --- Support views (ALL author_kinds + retryAfter!) ---
  add('support-list', supportHtmlMod.renderSupportList({
    sections: {
      active: { state: 'ready', requests: [{ id: 'fixture-req-1', subject: 'FixtureSubject', status: 'open', updatedAtMs: nowMs }] },
      closed: { state: 'ready', requests: [{ id: 'fixture-req-2', closedAtMs: nowMs - 86400000 }] },
      create: { state: 'ready' },
    },
    nowMs, csrf: 'fixture-csrf',
  }));
  add('support-detail-all-authors', supportHtmlMod.renderSupportDetail({
    request: { id: 'fixture-req-1', subject: 'FixtureSubject', status: 'proposed', createdAtMs: nowMs - 86400000, updatedAtMs: nowMs, closeScheduledAtMs: nowMs + 86400000 * 3 },
    messages: [
      { id: 'm1', author_kind: 'human', content: 'FixtureMessage', createdAtMs: nowMs - 3600000 },
      { id: 'm2', author_kind: 'operator', content: 'FixtureMessage', createdAtMs: nowMs - 3000000 },
      { id: 'm3', author_kind: 'agent', content: 'FixtureMessage', createdAtMs: nowMs - 2000000 },
      { id: 'm4', author_kind: 'anonymous', content: 'FixtureMessage', createdAtMs: nowMs - 1000000 },
      { id: 'm5', author_kind: 'internal', content: 'FixtureMessage', createdAtMs: nowMs - 500000 },
      { id: 'm6', author_kind: 'unknown', content: 'FixtureMessage', createdAtMs: nowMs - 250000 },
    ],
    attachments: [{ id: 'att-1', filename: 'fixture-log.txt', sizeBytes: 120, triageSummary: 'FixtureSummary' }],
    forms: { reply: { operationKey: 'reply' }, resolution: { operationKey: 'res', solvedOperationKey: 'sol' }, close: { operationKey: 'close' } },
    csrf: 'fixture-csrf', nowMs,
  }), { captureKey: 'account:/support' });
  add('support-removing', supportHtmlMod.renderSupportRemoving({
    id: 'fixture-req-1', retryAfter: '12', csrf: 'fixture-csrf',
  }));
  add('support-tombstone', supportHtmlMod.renderSupportTombstone({ tombstone: { id: 'fixture-req-1', createdAtMs: nowMs - 86400000, closedAtMs: nowMs } }));
  add('support-confirm', supportHtmlMod.renderSupportConfirmationRequired({ id: 'fixture-req-1', csrf: 'fixture-csrf', operationKey: 'close' }));
  add('support-not-found', supportHtmlMod.renderSupportNotFound());
  add('support-unavailable', supportHtmlMod.renderSupportUnavailable());

  // --- Contract-path pages (scoped to legal/statutory/English-only) ---
  add('cancel-contract-ordinary', htmlMod.renderCancelContract({
    menu, csrf: 'fixture-csrf', primaryEmail: 'fixture@example.invalid',
    choice: { def: { slug: 'backup', name: 'encrypted backup', path: '/services/backup' }, offered: false, unavailable: false, endDate: 'June 1, 2027' },
  }), { contractScoped: true });
  add('cancel-contract-unavailable', htmlMod.renderCancelContract({
    menu, csrf: 'fixture-csrf', primaryEmail: 'fixture@example.invalid',
    choice: { def: { slug: 'backup', name: 'encrypted backup', path: '/services/backup' }, offered: false, unavailable: true },
  }), { contractScoped: true });
  add('withdrawal-open', htmlMod.renderWithdrawal({
    def: { slug: 'backup', service: 'spb_hosted', name: 'encrypted backup', path: '/services/backup' },
    menu, csrf: 'fixture-csrf', primaryEmail: 'fixture@example.invalid',
    state: 'open', purchasedAt: Math.floor(nowMs / 1000) - 86400 * 2, ruleShown: true, plan: samplePlan,
  }), { contractScoped: true });

  // Assert exact scenario count so no silent truncation passes.
  if (scenarios.length < EXPECTED_SCENARIO_COUNT) {
    throw new Error(`Expected >= ${EXPECTED_SCENARIO_COUNT} account scenarios, got ${scenarios.length}`);
  }

  const findings = [...exportFindings];
  const pages = new Map();
  for (const sc of scenarios) {
    if (sc.captureKey) pages.set(sc.captureKey, sc.html);
    const list = sc.contractScoped ? contractAllowlist : allowlist;
    findings.push(...scanHtml(sc.html, list, { skipPre: sc.skipPre, route: `account:${sc.name}` }));
  }

  // --- Transactional emails ---
  const sent = [];
  const fakeEnv = { EMAIL: { async send(msg) { sent.push(msg); return { messageId: `m-${sent.length}` }; } } };
  await emailMod.sendOtpEmail({ env: fakeEnv, address: 'fixture@example.invalid', code: '123456' });
  await emailMod.sendVerifyEmail({ env: fakeEnv, address: 'fixture@example.invalid', code: '654321' });
  for (const purpose of ['export', 'credential-change', 'delete', 'cancel']) {
    await emailMod.sendDeletionProofEmail({ env: fakeEnv, address: 'fixture@example.invalid', code: '112233', purpose, deadline: '2026-12-23' });
  }
  if (sent.length !== 6) {
    throw new Error(`Expected 6 transactional email renders, got ${sent.length}`);
  }
  for (let i = 0; i < sent.length; i += 1) {
    const msg = sent[i];
    const tag = `account:email[${i}]`;
    for (const issue of findUnbracketedDefects(msg.subject || '', allowlist)) {
      findings.push({ route: tag, surface: 'email:subject', ...issue });
    }
    for (const issue of findUnbracketedDefects(msg.text || '', allowlist)) {
      findings.push({ route: tag, surface: 'email:text', ...issue });
    }
    findings.push(...scanHtml(msg.html || '', allowlist, { route: tag }));
  }

  // Sanity check that fluent plural select stays wired on countText
  const pluralOne = accountI18n.countText('account.portal.minuteago', { count: 1 });
  const pluralFive = accountI18n.countText('account.portal.minuteago', { count: 5 });
  if (!pluralOne.includes('⟦') || !pluralFive.includes('⟦') || pluralOne === pluralFive) {
    findings.push({ route: 'account:plural-select', surface: 'i18n', kind: 'select-branch-failed', sample: `${pluralOne} | ${pluralFive}` });
  }

  return {
    stats: {
      ...transformed.stats,
      scenarios: scenarios.length,
      emails: sent.length,
    },
    findings,
    pages,
  };
}
