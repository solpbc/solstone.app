import { env as workerEnv } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index.js';
import { createRestoreGrant, restoreChallenge } from '../src/spb-restore-grant.js';
import { rotateTokenNonce } from '../src/spb-rotate.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';
import { base64UrlEncode, hashWithPepper } from '../src/crypto.js';
import { findRetiredSpbToken, upsertSpbBinding } from '../src/db.js';
import {
  fetchWithCtx,
  installConsoleSpy,
  installS3FetchMock,
  makeTestEnv,
  resetDb,
  rowCount,
  seedAccount,
  seedEntitlement,
  seedSession,
  seedSpbBinding,
} from './helpers.js';

const INSTANCE_ID = '11111111-1111-1111-1111-111111111111';
const BROKER_TOKEN = 'spb-broker-token';
const SPB_SERVICE = 'spb_hosted';
const BACKUP_ACTIONS = [
  'HeadObject',
  'GetObject',
  'GetBucketLocation',
  'ListObjectsV1',
  'ListObjectsV2',
  'ListMultipartUploads',
  'ListParts',
  'PutObject',
  'CreateMultipartUpload',
  'UploadPart',
  'CompleteMultipartUpload',
  'AbortMultipartUpload',
];
const MAINTENANCE_ACTIONS = [...BACKUP_ACTIONS, 'DeleteObject', 'DeleteObjects'];
const HUB_URL = 'https://extro.solpbc.org/hooks/security';
const ENTITLEMENT_CASES = [
  ['active', { status: 'active' }, 200],
  ['comp-active', { status: 'active', source: 'comp', currentPeriodEnd: null }, 200],
  ['in-grace past_due', { status: 'past_due', currentPeriodEnd: 'future' }, 200],
  ['out-of-grace past_due', { status: 'past_due', currentPeriodEnd: 'past' }, 402],
  ['past_due without a period end', { status: 'past_due', currentPeriodEnd: null }, 402],
  ['lapsed', { status: 'lapsed' }, 402],
  ['canceled', { status: 'canceled' }, 402],
  ['missing', null, 402],
];

describe('spb credential broker', () => {
  beforeEach(async () => {
    await resetDb();
    vi.restoreAllMocks();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('mints backup credentials with the Cloudflare R2 local-signing JWT shape', async () => {
    const { testEnv, account, prefix } = await seedBrokerReady();

    const response = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);
    const body = await response.json();

    expect(response.status).toBe(200);
    expect(Object.keys(body)).toEqual([
      'access_key_id',
      'secret_access_key',
      'session_token',
      'endpoint',
      'bucket',
      'prefix',
      'expires_at',
    ]);
    const { jwt, header, claims } = decodeSessionToken(body.session_token);
    expect(header).toEqual({ alg: 'HS256', typ: 'JWT' });
    expect(claims.iss).toBe(testEnv.R2_PARENT_ACCESS_KEY_ID);
    expect(claims.sub).toBe(testEnv.R2_ACCOUNT_ID);
    expect(claims.aud).toBe(`${testEnv.R2_ACCOUNT_ID}.r2.cloudflarestorage.com`);
    expect(claims.bucket).toBe(testEnv.R2_BUCKET);
    expect(claims.paths).toEqual({ prefixPaths: [prefix] });
    expect(Object.prototype.hasOwnProperty.call(claims.paths, 'objectPaths')).toBe(false);
    expect(Object.prototype.hasOwnProperty.call(claims, 'scope')).toBe(false);
    expect(claims.actions).toEqual(BACKUP_ACTIONS);
    expect(claims.exp).toBe(claims.iat + 259200);
    expect(body.access_key_id).toBe(testEnv.R2_PARENT_ACCESS_KEY_ID);
    expect(body.secret_access_key).toBe(await sha256Hex(jwt));
    expect(body.session_token).toBe(btoa(`jwt/${jwt}`));
    expect(body.endpoint).toBe(`https://${testEnv.R2_ACCOUNT_ID}.r2.cloudflarestorage.com`);
    expect(body.bucket).toBe(testEnv.R2_BUCKET);
    expect(body.prefix).toBe(prefix);
    expect(body.expires_at).toBe(new Date(claims.exp * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z'));
    expect(body.expires_at).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/);

    await expect(auditRows()).resolves.toEqual([expect.objectContaining({
      account_id: account.accountId,
      instance_id: INSTANCE_ID,
      prefix,
      scope: 'backup',
      ttl: 259200,
      outcome: 'minted',
    })]);
  });

  it('keeps the current writer while browsing and delivers the same replacement after a signed transfer retry', async () => {
    const { testEnv, accountId, instanceId, grant, promotion, call, state } = await seedRestore();
    const read = await call({ scope: 'restore' }, grant);
    expect(read.status).toBe(200);
    const { claims } = decodeSessionToken((await read.json()).session_token);
    expect(claims.paths.prefixPaths).toEqual([`users/${accountId}/${instanceId}/`]);
    expect(claims.actions).toEqual(['HeadObject', 'GetObject', 'GetBucketLocation', 'ListObjectsV1', 'ListObjectsV2']);
    expect((await call({ scope: 'operated' }, 'existing-writer')).status).toBe(200);
    const original = await state();
    await expectError(await call({ scope: 'restore-confirm' }, grant), 403, 'journal_proof_required');
    expect(await state()).toEqual(original);
    expect(await rowCount('spb_retired_tokens')).toBe(0);
    const first = await call(promotion, grant);
    expect(first.status).toBe(200);
    const writer = await first.json();
    expect((await call({ scope: 'restore' }, grant)).status).toBe(200);
    const retry = await call(promotion, grant);
    expect(retry.status).toBe(200);
    expect(await retry.json()).toEqual(writer);
    expect(await state()).toMatchObject({
      token_hash: await hashWithPepper(writer.broker_token, testEnv),
      first_enrolled_at: original.created_at,
    });
    await expectWriter(call, writer.broker_token, `users/${accountId}/${instanceId}/`);
    await expectWriter(call, BROKER_TOKEN, `users/${accountId}/${INSTANCE_ID}/`);
    expect(await rowCount('spb_retired_tokens')).toBe(1);
  });

  it('promotes a journal with a null writer and leaves no retirement', async () => {
    const { grant, promotion, call, accountId, instanceId } = await seedRestore(null);
    const response = await call(promotion, grant);
    expect(response.status).toBe(200);
    await expectWriter(call, (await response.json()).broker_token, `users/${accountId}/${instanceId}/`);
    expect(await rowCount('spb_retired_tokens')).toBe(0);
  });

  it('refuses a signed transfer after the binding disappears', async () => {
    const { testEnv, accountId, instanceId, grant, promotion, call, state } = await seedRestore();
    await testEnv.DB.prepare('DELETE FROM spb_bindings WHERE account_id=? AND instance_id=?')
      .bind(accountId, instanceId).run();
    await expectError(await call(promotion, grant), 409, 'restore_changed');
    expect(await state()).toBeNull();
    expect(await rowCount('spb_retired_tokens')).toBe(0);
  });

  it('refuses a transfer if only the generation changes before the promotion batch', async () => {
    const { testEnv, accountId, instanceId, grant, promotion, call, state } = await seedRestore();
    const original = await state();
    const db = testEnv.DB;
    const racingDB = {
      prepare: sql => db.prepare(sql),
      async batch(statements) {
        await db.prepare("UPDATE spb_enrollments SET repository_generation='changed' WHERE account_id=? AND instance_id=?")
          .bind(accountId, instanceId).run();
        return db.batch(statements);
      },
    };
    const response = await worker.fetch(credentialsRequest(promotion, grant), { ...testEnv, DB: racingDB });
    await expectError(response, 409, 'restore_changed');
    expect(await state()).toEqual({ ...original, repository_generation: 'changed' });
    await expectError(await call({ scope: 'restore' }, grant), 409, 'restore_changed');
    expect(await rowCount('spb_retired_tokens')).toBe(0);
  });

  it('keeps the winning writer and retires only the predecessors of signed transfers', async () => {
    const { testEnv, accountId, instanceId, grant, promotion, call, state, attempt } = await seedRestore();
    const original = await state();
    const competing = await attempt(original.token_hash);
    const start = Date.now();
    const first = await call(promotion, grant);
    expect(first.status).toBe(200);
    const current = await state();
    expect(current.token_hash).toBe(await hashWithPepper((await first.json()).broker_token, testEnv));
    await expectError(await call(competing.promotion, competing.grant), 409, 'restore_changed');
    expect(await state()).toEqual(current);
    expect(await rowCount('spb_retired_tokens')).toBe(1);

    const next = await attempt(current.token_hash);
    const second = await call(next.promotion, next.grant);
    expect(second.status).toBe(200);
    const { broker_token } = await second.json();
    expect(await state()).toMatchObject({
      token_hash: await hashWithPepper(broker_token, testEnv), first_enrolled_at: original.created_at,
    });
    await expectWriter(call, broker_token, `users/${accountId}/${instanceId}/`);
    expect(await rowCount('spb_retired_tokens')).toBe(2);
    for (const hash of [original.token_hash, current.token_hash]) {
      expect(await findRetiredSpbToken(testEnv.DB, hash)).toEqual({ account_id: accountId, instance_id: instanceId });
      const retired = await testEnv.DB.prepare('SELECT retired_at FROM spb_retired_tokens WHERE token_hash=?')
        .bind(hash).first('retired_at');
      expect(retired).toBeGreaterThanOrEqual(start);
      expect(retired).toBeLessThanOrEqual(Date.now());
    }
    expect(await findRetiredSpbToken(testEnv.DB, 'missing-hash')).toBeNull();
  });

  it('registers a public verifier with the current journal signer and writer', async () => {
    const {testEnv,account}=await seedBrokerReady();
    const journal=await generateReachKeyPair();
    const writer='test-journal-writer';
    await seedSpbBinding({accountId:account.accountId,instanceId:journal.instanceId,tokenHash:await hashWithPepper(writer,testEnv)});
    const call=body=>worker.fetch(credentialsRequest(body,writer),testEnv);
    expect(await (await call({scope:'verifier-state'})).json()).toEqual({revision:null,verifier:null,key_object:null});
    const verifier='tmny16pJpgB6OZG3sg_ahGRmPm72RokbOI22Ro-_3J4';
    const keyObject='a'.repeat(64);
    const nonce='spb-verifier-v1/'+await sha256Hex(JSON.stringify([account.accountId,journal.instanceId,await sha256Hex(writer),null,verifier,keyObject]));
    const assertion=await mintHomeReachAssertion({instanceId:journal.instanceId,privateKey:journal.privateKey,
      claims:{scope:'services.enable',service:'spb',nonce}});
    const response=await call({scope:'verifier-set',verifier,revision:null,key_object:keyObject,assertion,ca_pubkey:journal.publicKeyPem});
    expect(response.status).toBe(200);
    const {revision}=await response.json();
    expect(await (await call({scope:'verifier-state'})).json()).toEqual({revision,verifier,key_object:keyObject});
  });

  it('mints operated credentials for bounded backup and restore runs', async () => {
    const { testEnv } = await seedBrokerReady();

    const response = await worker.fetch(credentialsRequest({ scope: 'operated' }, BROKER_TOKEN), testEnv);
    const body = await response.json();
    const { claims } = decodeSessionToken(body.session_token);

    expect(response.status).toBe(200);
    expect(claims.actions).toEqual(MAINTENANCE_ACTIONS);
    expect(claims.actions).toEqual(expect.arrayContaining(['DeleteObject', 'DeleteObjects']));
    expect(claims.exp).toBe(claims.iat + 259200);
    await expect(auditRows()).resolves.toEqual([expect.objectContaining({
      scope: 'operated',
      ttl: 259200,
      outcome: 'minted',
    })]);
  });

  it('mints maintenance credentials for bounded destructive work', async () => {
    const { testEnv } = await seedBrokerReady();

    const response = await worker.fetch(credentialsRequest({ scope: 'maintenance' }, BROKER_TOKEN), testEnv);
    const body = await response.json();
    const { claims } = decodeSessionToken(body.session_token);

    expect(response.status).toBe(200);
    expect(claims.actions).toEqual(MAINTENANCE_ACTIONS);
    expect(claims.actions).toEqual(expect.arrayContaining(['DeleteObject', 'DeleteObjects']));
    expect(claims.exp).toBe(claims.iat + 86400);
    await expect(auditRows()).resolves.toEqual([expect.objectContaining({
      scope: 'maintenance',
      ttl: 86400,
      outcome: 'minted',
    })]);
  });

  it('derives prefix only from the binding, never request body fields', async () => {
    const { testEnv, prefix } = await seedBrokerReady();

    const response = await worker.fetch(
      credentialsRequest({
        scope: 'backup',
        prefix: 'users/EVIL/x/',
        bucket: 'evil',
        account_id: 'EVIL',
        instance_id: 'EVIL',
      }, BROKER_TOKEN),
      testEnv
    );
    const body = await response.json();
    const { claims } = decodeSessionToken(body.session_token);

    expect(response.status).toBe(200);
    expect(body.prefix).toBe(prefix);
    expect(body.bucket).toBe(testEnv.R2_BUCKET);
    expect(claims.paths.prefixPaths).toEqual([prefix]);
    expect(JSON.stringify(body)).not.toContain('EVIL');
    expect(JSON.stringify(claims)).not.toContain('EVIL');
  });

  it.each(ENTITLEMENT_CASES)('serves the expected result for %s entitlement', async (_label, entitlement, status) => {
    const nowSeconds = Math.floor(Date.now() / 1000);
    const resolvedEntitlement = entitlement?.currentPeriodEnd === 'future'
      ? { ...entitlement, currentPeriodEnd: nowSeconds + 60 }
      : entitlement?.currentPeriodEnd === 'past'
        ? { ...entitlement, currentPeriodEnd: nowSeconds - 15 * 86400 }
        : entitlement;
    const { testEnv } = await seedBrokerReady({ entitlement: resolvedEntitlement });

    const response = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);

    expect(response.status).toBe(status);
    if (status === 402) {
      expect(await response.json()).toEqual({ error: 'needs_subscription' });
      await expect(auditRows()).resolves.toEqual([expect.objectContaining({
        outcome: 'refused_entitlement',
        scope: null,
        ttl: null,
      })]);
    }
  });

  it('does not write D1 audit rows for pre-identity auth refusals', async () => {
    await expectAuthRefusal(credentialsRequest({ scope: 'backup' }));
    await expectAuthRefusal(credentialsRequest({ scope: 'backup' }, null, { Authorization: 'not bearer' }));

    await resetDb();
    const { testEnv } = await seedBrokerReady();
    const unknown = await worker.fetch(credentialsRequest({ scope: 'backup' }, 'unknown-token'), testEnv);
    await expectError(unknown, 401, 'invalid_token');
    expect(await rowCount('spb_mint_audit')).toBe(0);

    await resetDb();
    const dispatchSeeded = await seedBrokerReady({ tokenPepper: 'dispatch' });
    const wrongPepper = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), dispatchSeeded.testEnv);
    await expectError(wrongPepper, 401, 'invalid_token');
    expect(await rowCount('spb_mint_audit')).toBe(0);

    await resetDb();
    const account = await seedAccount();
    const session = await seedSession(account.accountId);
    const cookieOnly = await worker.fetch(credentialsRequest({ scope: 'backup' }, null, {
      Cookie: session.cookie,
    }), makeTestEnv());
    await expectError(cookieOnly, 401, 'invalid_token');
    expect(await rowCount('spb_mint_audit')).toBe(0);
  });

  it('uses the lapsed binding only for identity; entitlement decides serving', async () => {
    const { testEnv } = await seedBrokerReady({ lapsedAt: 123 });

    const response = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);

    expect(response.status).toBe(200);
    await expect(auditRows()).resolves.toEqual([expect.objectContaining({
      outcome: 'minted',
    })]);
  });

  it('rejects bad scope after identity and writes a post-identity audit row', async () => {
    const { testEnv, account, prefix } = await seedBrokerReady();

    const response = await worker.fetch(credentialsRequest({ scope: 'bogus' }, BROKER_TOKEN), testEnv);

    await expectError(response, 400, 'invalid_scope');
    await expect(auditRows()).resolves.toEqual([expect.objectContaining({
      account_id: account.accountId,
      instance_id: INSTANCE_ID,
      prefix,
      scope: null,
      ttl: null,
      outcome: 'refused_scope',
    })]);
  });

  it('rejects missing and unparseable scope after identity', async () => {
    await seedBrokerReady();
    await expectScopeRefusal(credentialsRequest({}, BROKER_TOKEN));

    await resetDb();
    await seedBrokerReady();
    await expectScopeRefusal(credentialsRequestRaw('{', BROKER_TOKEN));
  });

  it('keeps the kill switch default-off without writing pre-identity audit rows', async () => {
    await expectKillSwitch(makeTestEnv({ SPB_MINT_ENABLED: 'false' }));
    const unsetEnv = makeTestEnv();
    delete unsetEnv.SPB_MINT_ENABLED;
    await expectKillSwitch(unsetEnv);
  });

  it('does not log broker tokens or minted credentials', async () => {
    const spy = installConsoleSpy();
    const { testEnv } = await seedBrokerReady();
    try {
      const response = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);
      expect(response.status).toBe(200);
      const body = await response.json();
      const { jwt } = decodeSessionToken(body.session_token);

      spy.assertNoSecrets([
        testEnv.R2_PARENT_SECRET_ACCESS_KEY,
        body.secret_access_key,
        body.session_token,
        jwt,
        BROKER_TOKEN,
      ]);
    } finally {
      spy.restore();
    }
  });

  it('emits refusal hub events with only approved fields and never for mints', async () => {
    const mintCalls = [];
    installHubStub(mintCalls);
    const minted = await seedBrokerReady({ testEnv: makeTestEnv({ HUB_WEBHOOK_URL: HUB_URL }) });
    const mintedResult = await fetchWithCtx(
      worker,
      credentialsRequest({ scope: 'backup' }, BROKER_TOKEN),
      minted.testEnv
    );
    expect(mintedResult.response.status).toBe(200);
    expect(mintCalls).toHaveLength(0);
    vi.unstubAllGlobals();

    const refusalCalls = [];
    installHubStub(refusalCalls);
    await resetDb();
    const refused = await seedBrokerReady({
      testEnv: makeTestEnv({ HUB_WEBHOOK_URL: HUB_URL, HUB_WEBHOOK_SECRET: 'hub-secret' }),
    });
    const refusedResult = await fetchWithCtx(
      worker,
      credentialsRequest({ scope: 'bogus' }, BROKER_TOKEN),
      refused.testEnv
    );

    expect(refusedResult.response.status).toBe(400);
    expect(refusalCalls).toHaveLength(1);
    expect(refusalCalls[0].headers['x-hub-secret']).toBe('hub-secret');
    expect(Object.keys(refusalCalls[0].body).sort()).toEqual([
      'account_ref',
      'identified',
      'instance_ref',
      'office',
      'outcome',
      'tier',
      'ts',
      'type',
    ]);
    expect(refusalCalls[0].body).toMatchObject({
      office: 'cso',
      type: 'spb_mint_refused',
      tier: 'T4',
      outcome: 'refused_scope',
      identified: true,
    });
    expect(refusalCalls[0].body.account_ref).toMatch(/^[A-Za-z0-9_-]{20,}$/);
    expect(refusalCalls[0].body.instance_ref).toMatch(/^[A-Za-z0-9_-]{20,}$/);
    expect(refusalCalls[0].body).not.toHaveProperty('account_id');
    expect(refusalCalls[0].body).not.toHaveProperty('instance_id');
  });

  it('emits pre-identity refusal alerts without D1 audit rows', async () => {
    const calls = [];
    installHubStub(calls);
    const testEnv = makeTestEnv({ HUB_WEBHOOK_URL: HUB_URL });

    const { response } = await fetchWithCtx(
      worker,
      credentialsRequest({ scope: 'backup' }),
      testEnv
    );

    await expectError(response, 401, 'invalid_token');
    expect(await rowCount('spb_mint_audit')).toBe(0);
    expect(calls).toHaveLength(1);
    expect(calls[0].body).toMatchObject({
      type: 'spb_mint_refused',
      tier: 'T4',
      outcome: 'refused_binding',
      identified: false,
      account_ref: null,
      instance_ref: null,
    });
  });

  it('identifies a superseded writer without a mint audit and honors the kill switch first', async () => {
    const { testEnv, accountId, instanceId, grant, promotion, call } = await seedRestore();
    expect((await call(promotion, grant)).status).toBe(200);
    const request = () => credentialsRequest({ scope: 'backup' }, 'existing-writer');
    await expectError(await worker.fetch(request(), { ...testEnv, SPB_MINT_ENABLED: 'false' }), 503, 'mint_disabled');

    const calls = [];
    installHubStub(calls);
    const { response } = await fetchWithCtx(worker, request(), { ...testEnv, HUB_WEBHOOK_URL: HUB_URL });
    await expectError(response, 401, 'binding_superseded');
    expect(await rowCount('spb_mint_audit')).toBe(0);
    expect(calls).toHaveLength(1);
    expect(calls[0].body).toMatchObject({
      type: 'spb_mint_refused',
      tier: 'T4',
      outcome: 'refused_superseded',
      identified: true,
      account_ref: await hashWithPepper(`hub:account:${accountId}`, testEnv),
      instance_ref: await hashWithPepper(`hub:instance:${instanceId}`, testEnv),
    });
    expect(calls[0].body).not.toHaveProperty('account_id');
    expect(calls[0].body).not.toHaveProperty('instance_id');
  });

  it('keeps audit rows free of secrets after mint and post-identity refusal', async () => {
    const { testEnv } = await seedBrokerReady();
    const mint = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);
    const mintBody = await mint.json();
    const { jwt } = decodeSessionToken(mintBody.session_token);
    assertAuditHasNoSecrets([
      testEnv.R2_PARENT_SECRET_ACCESS_KEY,
      jwt,
      mintBody.secret_access_key,
      mintBody.session_token,
    ], await auditRows());

    await resetDb();
    const refused = await seedBrokerReady();
    await worker.fetch(credentialsRequest({ scope: 'bogus-secret-scope' }, BROKER_TOKEN), refused.testEnv);
    assertAuditHasNoSecrets([
      refused.testEnv.R2_PARENT_SECRET_ACCESS_KEY,
      'bogus-secret-scope',
    ], await auditRows());
  });

  describe('storage-pass rotation (rotate-token and rotate-confirm)', () => {
    async function seedRotatable({ token = 'spb-writer-t1', entitlement = { status: 'active' } } = {}) {
      const testEnv = makeTestEnv({
        HUB_WEBHOOK_URL: HUB_URL,
        HUB_WEBHOOK_SECRET: 'hub-secret-test',
      });
      const account = await seedAccount({ email: 'rotate@example.com', testEnv });
      if (entitlement) {
        await seedEntitlement({ accountId: account.accountId, service: SPB_SERVICE, ...entitlement });
      }
      const journal = await generateReachKeyPair();
      const createdAt = Date.now() - 60_000;
      const tokenHash = await hashWithPepper(token, testEnv);
      expect(await upsertSpbBinding(testEnv.DB, {
        accountId: account.accountId,
        instanceId: journal.instanceId,
        tokenHash,
        nowMs: createdAt,
      })).toBe(true);
      const state = () => testEnv.DB.prepare(
        `SELECT b.*, e.first_enrolled_at, e.repository_generation
         FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
         WHERE b.account_id = ? AND b.instance_id = ?`
      ).bind(account.accountId, journal.instanceId).first();
      const call = async (body, bearer, envOverride = testEnv) => {
        const { response } = await fetchWithCtx(worker, credentialsRequest(body, bearer), envOverride);
        return response;
      };
      const signRotate = async (bearerToken, requestId, overrides = {}) => {
        const nonce = overrides.nonce ?? await rotateTokenNonce({
          accountId: overrides.accountId ?? account.accountId,
          instanceId: overrides.instanceId ?? journal.instanceId,
          token: overrides.token ?? bearerToken,
          requestId: overrides.requestId ?? requestId,
        });
        const signer = overrides.signer ?? journal;
        const assertion = await mintHomeReachAssertion({
          instanceId: signer.instanceId,
          privateKey: signer.privateKey,
          claims: {
            scope: 'services.enable',
            service: overrides.service ?? 'spb',
            nonce,
          },
        });
        return {
          scope: 'rotate-token',
          request_id: requestId,
          assertion,
          ca_pubkey: signer.publicKeyPem,
        };
      };
      return {
        testEnv,
        account,
        accountId: account.accountId,
        journal,
        instanceId: journal.instanceId,
        token,
        tokenHash,
        createdAt,
        state,
        call,
        signRotate,
      };
    }

    it('matches the canonical cross-repo nonce vector and rejects 1-char perturbations', async () => {
      const vector = {
        accountId: 'acct-test-vector',
        instanceId: '11111111-1111-1111-1111-111111111111',
        token: 'spb-rotate-vector-token',
        requestId: '0123456789abcdef0123456789abcdef',
      };
      const expected = 'spb-rotate-v1/dc7cc40d195fbdc388c79d415cc84eee8ffc2c3e0530abbfa7485fdaaf166a01';
      expect(await rotateTokenNonce(vector)).toBe(expected);
      for (const [key, perturbed] of [
        ['accountId', 'acct-test-vectos'],
        ['instanceId', '11111111-1111-1111-1111-111111111112'],
        ['token', 'spb-rotate-vector-tokem'],
        ['requestId', '0123456789abcdef0123456789abcdee'],
      ]) {
        expect(await rotateTokenNonce({ ...vector, [key]: perturbed })).not.toBe(expected);
      }

      const { accountId, instanceId, token, call, signRotate } = await seedRotatable();
      const requestId = '0123456789abcdef0123456789abcdef';
      for (const overrides of [
        { accountId: `${accountId.slice(0, -1)}x` },
        { instanceId: `${instanceId.slice(0, -1)}${instanceId.endsWith('a') ? 'b' : 'a'}` },
        { token: `${token.slice(0, -1)}x` },
        { requestId: '0123456789abcdef0123456789abcdee' },
      ]) {
        const badBody = await signRotate(token, requestId, overrides);
        const badResp = await call(badBody, token);
        await expectError(badResp, 403, 'journal_proof_required');
      }
      const okResp = await call(await signRotate(token, requestId), token);
      expect(okResp.status).toBe(200);
    });

    it.each(['operated', 'maintenance'])('rotates cleanly and promotes on first %s mint without retiring into binding_superseded', async (mintScope) => {
      const hubCalls = [];
      installHubStub(hubCalls);
      const consoleSpy = installConsoleSpy();
      const { testEnv, accountId, instanceId, token, tokenHash, state, call, signRotate } = await seedRotatable();
      const before = await state();

      const rotateResp = await call(await signRotate(token, 'req-rotate-happy-01'), token);
      expect(rotateResp.status).toBe(200);
      expect(rotateResp.headers.get('Cache-Control')).toBe('no-store');
      const { broker_token: nextToken } = await rotateResp.json();
      expect(typeof nextToken).toBe('string');
      expect(nextToken).not.toBe(token);
      expect(nextToken.startsWith('restore1.')).toBe(false);

      const nextHash = await hashWithPepper(nextToken, testEnv);
      expect(await state()).toMatchObject({ token_hash: tokenHash, pending_token_hash: nextHash });
      expect(await rowCount('spb_retired_tokens')).toBe(0);
      expect(await rowCount('spb_mint_audit')).toBe(0);

      const mintResp = await call({ scope: mintScope }, nextToken);
      expect(mintResp.status).toBe(200);
      const mintBody = await mintResp.json();
      expect(Object.keys(mintBody)).toEqual([
        'access_key_id',
        'secret_access_key',
        'session_token',
        'endpoint',
        'bucket',
        'prefix',
        'expires_at',
      ]);
      expect(mintBody.prefix).toBe(`users/${accountId}/${instanceId}/`);

      const after = await state();
      expect(after.token_hash).toBe(nextHash);
      expect(after.pending_token_hash).toBeNull();
      expect(after.last_seen_at).toBeGreaterThanOrEqual(before.last_seen_at);
      expect(await rowCount('spb_retired_tokens')).toBe(0);

      const oldResp = await call({ scope: 'operated' }, token);
      expect(oldResp.status).toBe(401);
      const oldBody = await oldResp.json();
      expect(oldBody).toEqual({ error: 'invalid_token' });
      expect(oldBody.error).not.toBe('binding_superseded');
      expect(hubCalls).toEqual(expect.arrayContaining([
        expect.objectContaining({
          url: HUB_URL,
          body: expect.objectContaining({ outcome: 'refused_binding' }),
        }),
      ]));

      consoleSpy.assertNoSecrets([token, nextToken, tokenHash, nextHash]);
      assertAuditHasNoSecrets([token, nextToken, tokenHash, nextHash], await auditRows());
      assertAuditHasNoSecrets([token, nextToken, tokenHash, nextHash], hubCalls);
    });

    it('confirms via rotate-confirm idempotently, rejects provisional grants, and returns unified 409 under deletion/erasure', async () => {
      const consoleSpy = installConsoleSpy();
      const hubCalls = [];
      installHubStub(hubCalls);
      const { testEnv, accountId, instanceId, token, tokenHash, createdAt, state, call, signRotate } = await seedRotatable();

      const grant = await createRestoreGrant(testEnv, {
        accountId, instanceId, previousHash: tokenHash, createdAt, nowMs: Date.now(),
      });
      await expectError(await call({ scope: 'rotate-confirm' }, grant), 403, 'restore_proof_required');
      await expectError(await call(await signRotate(token, 'req-provisional-01'), grant), 403, 'restore_proof_required');

      const rotate1 = await call(await signRotate(token, 'req-confirm-000001'), token);
      expect(rotate1.status).toBe(200);
      const { broker_token: t2 } = await rotate1.json();
      const firstConfirm = await call({ scope: 'rotate-confirm' }, t2);
      expect(firstConfirm.status).toBe(200);
      expect(firstConfirm.headers.get('Cache-Control')).toBe('no-store');
      expect(await firstConfirm.json()).toEqual({ confirmed: true });

      const secondConfirm = await call({ scope: 'rotate-confirm' }, t2);
      expect(secondConfirm.status).toBe(200);
      expect(await secondConfirm.json()).toEqual({ confirmed: true });
      expect(await rowCount('spb_mint_audit')).toBe(0);
      expect(await rowCount('spb_retired_tokens')).toBe(0);
      await expectError(await call({ scope: 'operated' }, token), 401, 'invalid_token');

      // Stage t3 and test unified 409 deletion_in_progress both while pending and while active.
      const rotate2 = await call(await signRotate(t2, 'req-confirm-000002'), t2);
      expect(rotate2.status).toBe(200);
      const { broker_token: t3 } = await rotate2.json();
      await testEnv.DB.prepare(
        `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after)
         VALUES ('erase-1', ?, ?, ?, 'passkey', ?, ?)`
      ).bind(accountId, instanceId, createdAt, Date.now(), Date.now() + 60_000).run();
      await expectError(await call({ scope: 'rotate-confirm' }, t3), 409, 'deletion_in_progress');
      await expectError(await call({ scope: 'rotate-confirm' }, t2), 409, 'deletion_in_progress');
      expect((await state()).pending_token_hash).toBe(await hashWithPepper(t3, testEnv));

      consoleSpy.assertNoSecrets([token, t2, t3]);
      assertAuditHasNoSecrets([token, t2, t3], hubCalls);
    });

    it('handles crash-before-save overwrite, in-flight T1 mint, concurrent T2 operated mint, losing stale race, and pending T2 rotate-token retry', async () => {
      const hubCalls = [];
      installHubStub(hubCalls);
      const { testEnv, accountId, instanceId, token: t1, tokenHash: h1, state, call, signRotate } = await seedRotatable();

      // Crash before save: calling rotate-token twice with T1 overwrites pending_token_hash.
      const { broker_token: t2 } = await (await call(await signRotate(t1, 'req-crash-000001'), t1)).json();
      // Ordinary operated mint with T1 leaves pending_token_hash intact.
      expect((await call({ scope: 'operated' }, t1)).status).toBe(200);
      expect((await state()).pending_token_hash).toBe(await hashWithPepper(t2, testEnv));

      const { broker_token: t3 } = await (await call(await signRotate(t1, 'req-crash-000002'), t1)).json();
      await expectError(await call({ scope: 'operated' }, t2), 401, 'invalid_token');

      // Concurrent first use of T3: (a) simulate promotion slipping between the active
      // lookup and the atomic pending/active fallback batch (TOCTOU closed by batch).
      const h3 = await hashWithPepper(t3, testEnv);
      const db = testEnv.DB;
      let promotedBeforeFallback = false;
      const toctouDb = {
        prepare: (sql) => db.prepare(sql),
        async batch(statements) {
          if (!promotedBeforeFallback) {
            promotedBeforeFallback = true;
            await db.prepare(
              'UPDATE spb_bindings SET token_hash = pending_token_hash, pending_token_hash = NULL, last_seen_at = ? WHERE account_id = ? AND instance_id = ? AND pending_token_hash = ?'
            ).bind(Date.now(), accountId, instanceId, h3).run();
          }
          return db.batch(statements);
        },
      };
      const toctouResp = await call({ scope: 'operated' }, t3, { ...testEnv, DB: toctouDb });
      expect(toctouResp.status).toBe(200);
      expect((await state()).token_hash).toBe(h3);
      expect((await state()).pending_token_hash).toBeNull();
      await expectError(await call({ scope: 'operated' }, t1), 401, 'invalid_token');

      // (b) Simulate promotion between fallback lookup (matchedPending=true) and
      // promotePendingSpbToken batch, verifying scope: "operated" updates in-memory
      // binding.token_hash before reserveSpbMint.
      const { broker_token: t3b } = await (await call(await signRotate(t3, 'req-conc-0000001'), t3)).json();
      const h3b = await hashWithPepper(t3b, testEnv);
      let batchCalls = 0;
      const concurrentDb = {
        prepare: (sql) => db.prepare(sql),
        async batch(statements) {
          batchCalls++;
          if (batchCalls === 2) {
            await db.prepare(
              'UPDATE spb_bindings SET token_hash = pending_token_hash, pending_token_hash = NULL, last_seen_at = ? WHERE account_id = ? AND instance_id = ? AND pending_token_hash = ?'
            ).bind(Date.now(), accountId, instanceId, h3b).run();
          }
          return db.batch(statements);
        },
      };
      const concurrentResp = await call({ scope: 'operated' }, t3b, { ...testEnv, DB: concurrentDb });
      expect(concurrentResp.status).toBe(200);
      expect((await state()).token_hash).toBe(h3b);
      expect((await state()).pending_token_hash).toBeNull();
      await expectError(await call({ scope: 'operated' }, t3), 401, 'invalid_token');

      // Pending-token rotate-token retry: stage T4, then call rotate-token with Bearer T4.
      const { broker_token: t4 } = await (await call(await signRotate(t3b, 'req-retry-000001'), t3b)).json();
      const t4RetryResp = await call(await signRotate(t4, 'req-retry-000002'), t4);
      expect(t4RetryResp.status).toBe(200);
      const { broker_token: t5 } = await t4RetryResp.json();
      expect((await state()).token_hash).toBe(await hashWithPepper(t4, testEnv));
      expect((await state()).pending_token_hash).toBe(await hashWithPepper(t5, testEnv));
      await expectError(await call({ scope: 'operated' }, t3b), 401, 'invalid_token');

      // Losing-race stale pending promotion (blocked === 0): portal replaces token between lookup and batch.
      const portalHash = await hashWithPepper('portal-replacement-token', testEnv);
      let losingBatchCalls = 0;
      const losingRaceDb = {
        prepare: (sql) => db.prepare(sql),
        async batch(statements) {
          losingBatchCalls++;
          if (losingBatchCalls === 2) {
            await upsertSpbBinding(db, {
              accountId,
              instanceId,
              tokenHash: portalHash,
              nowMs: Date.now(),
              allowReplacement: true,
            });
          }
          return db.batch(statements);
        },
      };
      const lostResp = await call({ scope: 'operated' }, t5, { ...testEnv, DB: losingRaceDb });
      expect(lostResp.status).toBe(401);
      expect(lostResp.headers.get('Cache-Control')).toBe('no-store');
      expect(await lostResp.json()).toEqual({ error: 'invalid_token' });
      expect((await state()).token_hash).toBe(portalHash);
      expect((await state()).pending_token_hash).toBeNull();
      expect(hubCalls.at(-1)?.body?.outcome).toBe('refused_binding');
      expect(h1).toBeTruthy();
    });

    it('returns 409 backup_changed when token_hash changes concurrently in rotate-token or active rotate-confirm', async () => {
      const { testEnv, accountId, instanceId, token: t1, call, signRotate } = await seedRotatable();
      const db = testEnv.DB;
      const otherHash = await hashWithPepper('other-writer-token', testEnv);
      const wrapChange = () => {
        let changed = false;
        return {
          prepare: (sql) => db.prepare(sql),
          async batch(statements) {
            if (!changed) {
              changed = true;
              await db.prepare('UPDATE spb_bindings SET token_hash = ? WHERE account_id = ? AND instance_id = ?')
                .bind(otherHash, accountId, instanceId).run();
            }
            return db.batch(statements);
          },
        };
      };
      const rotateChanged = await call(await signRotate(t1, 'req-changed-00001'), t1, { ...testEnv, DB: wrapChange() });
      expect(rotateChanged.headers.get('Cache-Control')).toBe('no-store');
      await expectError(rotateChanged, 409, 'backup_changed');

      const confirmChanged = await call({ scope: 'rotate-confirm' }, 'other-writer-token', {
        ...testEnv,
        DB: {
          prepare: (sql) => db.prepare(sql),
          async batch(statements) {
            await db.prepare('UPDATE spb_bindings SET token_hash = ? WHERE account_id = ? AND instance_id = ?')
              .bind(await hashWithPepper('third-writer-token', testEnv), accountId, instanceId).run();
            return db.batch(statements);
          },
        },
      });
      expect(confirmChanged.headers.get('Cache-Control')).toBe('no-store');
      await expectError(confirmChanged, 409, 'backup_changed');
    });

    it('never promotes pending_token_hash on 400/403/402 refusals, supports pending verifier-set/state, and allows historical deletion/erasure rows', async () => {
      const { testEnv, accountId, instanceId, journal, token: t1, tokenHash: h1, createdAt, state, call, signRotate } = await seedRotatable();
      const { broker_token: t2 } = await (await call(await signRotate(t1, 'req-nopromote-001'), t1)).json();
      const h2 = await hashWithPepper(t2, testEnv);

      // Invalid request_id (400) and invalid CA proof (403) on rotate-token must NOT promote T2.
      await expectError(await call({ scope: 'rotate-token', request_id: 'short' }, t2), 400, 'invalid_request');
      await expectError(await call({ scope: 'rotate-token', request_id: 'valid-request-id-1234', assertion: 'bad', ca_pubkey: journal.publicKeyPem }, t2), 403, 'journal_proof_required');
      // Unknown scope (400) must NOT promote T2.
      await expectError(await call({ scope: 'unknown-scope' }, t2), 400, 'invalid_scope');
      // Invalid verifier-set proof (403) must NOT promote T2.
      const verifier = 'tmny16pJpgB6OZG3sg_ahGRmPm72RokbOI22Ro-_3J4';
      const keyObject = 'b'.repeat(64);
      await expectError(await call({
        scope: 'verifier-set',
        revision: null,
        verifier,
        key_object: keyObject,
        assertion: 'bad-assertion',
        ca_pubkey: journal.publicKeyPem,
      }, t2), 403, 'journal_proof_required');
      // Inactive entitlement (402) must NOT promote T2.
      await testEnv.DB.prepare("UPDATE entitlements SET status = 'canceled' WHERE account_id = ?").bind(accountId).run();
      await expectError(await call({ scope: 'operated' }, t2), 402, 'needs_subscription');
      await testEnv.DB.prepare("UPDATE entitlements SET status = 'active' WHERE account_id = ?").bind(accountId).run();

      // Confirm T1 is still active and T2 is still pending.
      expect(await state()).toMatchObject({ token_hash: h1, pending_token_hash: h2 });
      expect((await call({ scope: 'operated' }, t1)).status).toBe(200);

      // Positive twin: valid pending verifier-set promotes T2, persists verifier, and kills T1.
      const vNonce = 'spb-verifier-v1/' + await sha256Hex(JSON.stringify([
        accountId, instanceId, await sha256Hex(t2), null, verifier, keyObject,
      ]));
      const vAssertion = await mintHomeReachAssertion({
        instanceId,
        privateKey: journal.privateKey,
        claims: { scope: 'services.enable', service: 'spb', nonce: vNonce },
      });
      const vResp = await call({
        scope: 'verifier-set',
        revision: null,
        verifier,
        key_object: keyObject,
        assertion: vAssertion,
        ca_pubkey: journal.publicKeyPem,
      }, t2);
      expect(vResp.status).toBe(200);
      const { revision } = await vResp.json();
      expect(await state()).toMatchObject({
        token_hash: h2,
        pending_token_hash: null,
        recovery_verifier: verifier,
        verifier_revision: revision,
        recovery_key_object: keyObject,
      });
      await expectError(await call({ scope: 'operated' }, t1), 401, 'invalid_token');

      // Replaying T1's signed rotate-token assertion fails with 401 (with T1) and 403 (with T2).
      const t1Proof = await signRotate(t1, 'req-replay-000001');
      await expectError(await call(t1Proof, t1), 401, 'invalid_token');
      await expectError(await call(t1Proof, t2), 403, 'journal_proof_required');
      // Wrong instance / wrong service CA proofs fail 403.
      const otherJournal = await generateReachKeyPair();
      await expectError(await call(await signRotate(t2, 'req-wrong-inst-01', { signer: otherJournal }), t2), 403, 'journal_proof_required');
      await expectError(await call(await signRotate(t2, 'req-wrong-svc-001', { service: 'spp' }), t2), 403, 'journal_proof_required');

      // Pending verifier-state promotes cleanly too.
      const { broker_token: t3 } = await (await call(await signRotate(t2, 'req-vstate-000001'), t2)).json();
      const vStateResp = await call({ scope: 'verifier-state' }, t3);
      expect(vStateResp.status).toBe(200);
      expect(await vStateResp.json()).toEqual({ revision, verifier, key_object: keyObject });
      expect((await state()).token_hash).toBe(await hashWithPepper(t3, testEnv));
      expect((await state()).pending_token_hash).toBeNull();

      // Historical rows negative twin: cancelled deletion + verified erasure do NOT block rotation/promotion/confirm.
      const now = Date.now();
      await testEnv.DB.prepare(
        `INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, cancelled_at)
         VALUES ('del-cancelled', ?, 'cancelled', ?, ?, ?)`
      ).bind(accountId, now - 10_000, now + 10_000, now - 5_000).run();
      await testEnv.DB.prepare(
        `INSERT INTO spb_erasures (id, account_id, instance_id, binding_created_at, method, accepted_at, safe_after, verified_at)
         VALUES ('erase-done', ?, ?, ?, 'passkey', ?, ?, ?)`
      ).bind(accountId, instanceId, createdAt, now - 10_000, now - 5_000, now - 1_000).run();

      const { broker_token: t4 } = await (await call(await signRotate(t3, 'req-history-00001'), t3)).json();
      expect((await call({ scope: 'operated' }, t4)).status).toBe(200);
      expect((await call({ scope: 'rotate-confirm' }, t4)).status).toBe(200);

      // Active deletion blocks rotate-token with 409 deletion_in_progress, and an
      // unvalidated pending verifier-set under a deletion cancelled mid-flight
      // must NEVER promote pending_token_hash.
      const { broker_token: t5 } = await (await call(await signRotate(t4, 'req-ver-del-00001'), t4)).json();
      const h4 = await hashWithPepper(t4, testEnv);
      const h5 = await hashWithPepper(t5, testEnv);
      await testEnv.DB.prepare(
        `INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at)
         VALUES ('del-active', ?, 'requested', ?, ?)`
      ).bind(accountId, now, now + 86_400_000).run();
      await expectError(await call(await signRotate(t4, 'req-del-active-01'), t4), 409, 'deletion_in_progress');
      const db = testEnv.DB;
      const cancelMidFlightDb = {
        prepare(sql) {
          const stmt = db.prepare(sql);
          if (sql.includes('still_bound')) {
            return {
              bind(...args) {
                const bound = stmt.bind(...args);
                return {
                  async first() {
                    await db.prepare("UPDATE account_deletions SET phase = 'cancelled', cancelled_at = ? WHERE operation_id = 'del-active'")
                      .bind(now + 1000).run();
                    return bound.first();
                  },
                };
              },
            };
          }
          return stmt;
        },
        batch: (statements) => db.batch(statements),
      };
      const midFlightRefusal = await call({
        scope: 'verifier-set',
        revision: null,
        verifier,
        key_object: keyObject,
        assertion: 'invalid-proof',
        ca_pubkey: journal.publicKeyPem,
      }, t5, { ...testEnv, DB: cancelMidFlightDb });
      await expectError(midFlightRefusal, 409, 'backup_changed');
      expect(await state()).toMatchObject({ token_hash: h4, pending_token_hash: h5 });
    });

    it('invalidates pending restore grants and erase challenges on promotion, and clears pending_token_hash on portal reconnect or restore', async () => {
      const { testEnv, accountId, instanceId, journal, token: t1, tokenHash: h1, createdAt, state, call, signRotate } = await seedRotatable();

      // Create a restore1. grant and a real /services/backup/erase/start challenge bound to T1.
      const grant = await createRestoreGrant(testEnv, {
        accountId, instanceId, previousHash: h1, createdAt, nowMs: Date.now(),
      });
      const restoreAssertion = await mintHomeReachAssertion({
        instanceId,
        privateKey: journal.privateKey,
        claims: { scope: 'services.enable', service: 'spb', nonce: await restoreChallenge(grant) },
      });
      const pair = await crypto.subtle.generateKey('Ed25519', true, ['sign', 'verify']);
      const verifier = base64UrlEncode(new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey)));
      const keyId = 'c'.repeat(64);
      await testEnv.DB.prepare('UPDATE spb_bindings SET recovery_verifier = ?, recovery_key_object = ? WHERE account_id = ? AND instance_id = ?')
        .bind(verifier, keyId, accountId, instanceId).run();
      const { cookie } = await seedSession(accountId, { testEnv });
      const eraseEnv = makeTestEnv({ SPB_SWEEP_ENABLED: 'true' });
      installS3FetchMock(eraseEnv, {
        default: () => new Response(null, { status: 200 }),
      });
      const sendErase = (step, data) => worker.fetch(new Request(`https://services.solstone.app/services/backup/erase/${step}`, {
        method: 'POST',
        headers: { Cookie: cookie, Origin: 'https://services.solstone.app', 'Content-Type': 'application/json' },
        body: JSON.stringify({ instance_id: instanceId, ...data }),
      }), eraseEnv);
      const eraseStart = await sendErase('start', { method: 'recovery_key', ack_sole_copy: true });
      expect(eraseStart.status).toBe(200);
      const { id: challengeId, challenge } = await eraseStart.json();
      const eraseSignature = base64UrlEncode(new Uint8Array(await crypto.subtle.sign(
        'Ed25519',
        pair.privateKey,
        new TextEncoder().encode(challenge),
      )));

      // Rotate and promote T2.
      const { broker_token: t2 } = await (await call(await signRotate(t1, 'req-inval-0000001'), t1)).json();
      expect((await call({ scope: 'rotate-confirm' }, t2)).status).toBe(200);

      // Both restore read and restore-confirm immediately return 409 restore_changed.
      await expectError(await call({ scope: 'restore' }, grant), 409, 'restore_changed');
      await expectError(await call({
        scope: 'restore-confirm',
        assertion: restoreAssertion,
        ca_pubkey: journal.publicKeyPem,
      }, grant), 409, 'restore_changed');

      // Real /services/backup/erase/finish bound to T1's writer_hash immediately returns 409 backup_changed with 0 erasures.
      await expectError(await sendErase('finish', { id: challengeId, signature: eraseSignature }), 409, 'backup_changed');
      expect(await rowCount('spb_erasures')).toBe(0);

      // Portal replacement clears pending_token_hash = NULL.
      const { broker_token: t3 } = await (await call(await signRotate(t2, 'req-inval-0000002'), t2)).json();
      const portalToken = 'portal-new-pass';
      expect(await upsertSpbBinding(testEnv.DB, {
        accountId,
        instanceId,
        tokenHash: await hashWithPepper(portalToken, testEnv),
        nowMs: Date.now(),
        allowReplacement: true,
      })).toBe(true);
      expect((await state()).pending_token_hash).toBeNull();
      await expectError(await call({ scope: 'operated' }, t3), 401, 'invalid_token');

      // promoteRestore also clears pending_token_hash = NULL.
      const { broker_token: t4 } = await (await call(await signRotate(portalToken, 'req-inval-0000003'), portalToken)).json();
      const portalHash = await hashWithPepper(portalToken, testEnv);
      const grant2 = await createRestoreGrant(testEnv, {
        accountId, instanceId, previousHash: portalHash, createdAt, nowMs: Date.now(),
      });
      const restoreAssertion2 = await mintHomeReachAssertion({
        instanceId,
        privateKey: journal.privateKey,
        claims: { scope: 'services.enable', service: 'spb', nonce: await restoreChallenge(grant2) },
      });
      const promoted = await call({
        scope: 'restore-confirm',
        assertion: restoreAssertion2,
        ca_pubkey: journal.publicKeyPem,
      }, grant2);
      expect(promoted.status).toBe(200);
      expect((await state()).pending_token_hash).toBeNull();
      await expectError(await call({ scope: 'operated' }, t4), 401, 'invalid_token');
    });
  });
});

async function seedRestore(token = 'existing-writer') {
  const { testEnv, account: { accountId } } = await seedBrokerReady();
  const { instanceId, privateKey, publicKeyPem } = await generateReachKeyPair();
  const createdAt = Date.now() - 60_000;
  const tokenHash = token === null ? null : await hashWithPepper(token, testEnv);
  expect(await upsertSpbBinding(testEnv.DB, { accountId, instanceId, tokenHash, nowMs: createdAt })).toBe(true);
  const state = () => testEnv.DB.prepare(`SELECT b.*, e.first_enrolled_at, e.repository_generation
    FROM spb_bindings b LEFT JOIN spb_enrollments e USING(account_id, instance_id)
    WHERE b.account_id=? AND b.instance_id=?`).bind(accountId, instanceId).first();
  const call = (body, bearer) => worker.fetch(credentialsRequest(body, bearer), testEnv);
  async function attempt(previousHash) {
    const grant = await createRestoreGrant(testEnv, { accountId, instanceId, previousHash, createdAt, nowMs: Date.now() });
    const assertion = await mintHomeReachAssertion({
      instanceId, privateKey,
      claims: { scope: 'services.enable', service: 'spb', nonce: await restoreChallenge(grant) },
    });
    return { grant, promotion: { scope: 'restore-confirm', assertion, ca_pubkey: publicKeyPem } };
  }
  return { testEnv, accountId, instanceId, state, call, attempt, ...await attempt(tokenHash) };
}

async function expectWriter(call, token, prefix) {
  const response = await call({ scope: 'operated' }, token);
  expect(response.status).toBe(200);
  const body = await response.json();
  expect(body.prefix).toBe(prefix);
  expect(decodeSessionToken(body.session_token).claims.paths.prefixPaths).toEqual([prefix]);
}

async function seedBrokerReady({
  testEnv = makeTestEnv(),
  token = BROKER_TOKEN,
  tokenPepper = 'default',
  entitlement = { status: 'active' },
  lapsedAt = null,
} = {}) {
  const account = await seedAccount({ email: 'spb@example.com', testEnv });
  if (entitlement) {
    await seedEntitlement({
      accountId: account.accountId,
      service: SPB_SERVICE,
      ...entitlement,
    });
  }
  const tokenHash = tokenPepper === 'dispatch'
    ? await hashWithPepper(token, testEnv, 'DISPATCH_TOKEN_PEPPER')
    : await hashWithPepper(token, testEnv);
  await seedSpbBinding({
    accountId: account.accountId,
    instanceId: INSTANCE_ID,
    tokenHash,
    lapsedAt,
  });
  return {
    testEnv,
    account,
    token,
    prefix: `users/${account.accountId}/${INSTANCE_ID}/`,
  };
}

async function expectAuthRefusal(request) {
  const response = await worker.fetch(request, makeTestEnv());
  await expectError(response, 401, 'invalid_token');
  expect(await rowCount('spb_mint_audit')).toBe(0);
}

async function expectKillSwitch(testEnv) {
  const response = await worker.fetch(credentialsRequest({ scope: 'backup' }, BROKER_TOKEN), testEnv);
  await expectError(response, 503, 'mint_disabled');
  expect(await rowCount('spb_mint_audit')).toBe(0);
}

function credentialsRequest(body, bearer = null, headers = {}) {
  const requestHeaders = { 'Content-Type': 'application/json', ...headers };
  if (bearer !== null) requestHeaders.Authorization = `Bearer ${bearer}`;
  return new Request('https://services.solstone.app/backup/credentials', {
    method: 'POST',
    headers: requestHeaders,
    body: JSON.stringify(body),
  });
}

function credentialsRequestRaw(body, bearer = null, headers = {}) {
  const requestHeaders = { 'Content-Type': 'application/json', ...headers };
  if (bearer !== null) requestHeaders.Authorization = `Bearer ${bearer}`;
  return new Request('https://services.solstone.app/backup/credentials', {
    method: 'POST',
    headers: requestHeaders,
    body,
  });
}

async function expectScopeRefusal(request) {
  const response = await worker.fetch(request, makeTestEnv());
  await expectError(response, 400, 'invalid_scope');
  await expect(auditRows()).resolves.toEqual([expect.objectContaining({
    outcome: 'refused_scope',
    scope: null,
    ttl: null,
  })]);
}

async function expectError(response, status, error) {
  expect(response.status).toBe(status);
  expect(await response.json()).toEqual({ error });
}

function decodeSessionToken(sessionToken) {
  const token = atob(sessionToken);
  expect(token.startsWith('jwt/')).toBe(true);
  const jwt = token.slice(4);
  const parts = jwt.split('.');
  expect(parts).toHaveLength(3);
  return {
    jwt,
    header: decodeJwtPart(parts[0]),
    claims: decodeJwtPart(parts[1]),
  };
}

function decodeJwtPart(part) {
  return JSON.parse(new TextDecoder().decode(base64UrlDecode(part)));
}

function base64UrlDecode(value) {
  const padded = value.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (value.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function auditRows() {
  const { results } = await workerEnv.DB
    .prepare('SELECT account_id, instance_id, prefix, scope, ttl, outcome, ts FROM spb_mint_audit ORDER BY ts, rowid')
    .all();
  return results || [];
}

function installHubStub(calls) {
  vi.stubGlobal('fetch', vi.fn(async (url, init) => {
    calls.push({
      url,
      headers: Object.fromEntries(new Headers(init.headers).entries()),
      body: JSON.parse(init.body),
    });
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  }));
}

function assertAuditHasNoSecrets(secrets, rows) {
  const text = JSON.stringify(rows);
  for (const secret of secrets.filter(Boolean)) {
    expect(text).not.toContain(secret);
  }
}
