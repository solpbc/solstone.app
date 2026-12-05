import { env as workerEnv } from 'cloudflare:test';
import {
  decodeProtectedHeader,
  exportJWK,
  exportSPKI,
  generateKeyPair,
  importJWK,
  jwtVerify,
  SignJWT,
} from 'jose';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index.js';
import { base64UrlEncode } from '../src/crypto.js';
import { labelFromRandomBytes } from '../src/mcp-bridge.js';
import { installFakeSolstoneMeZone } from './fake-solstone-me-zone.js';
import {
  fetchWithCtx,
  installConsoleSpy,
  makeTestEnv,
  resetDb,
  rowCount,
  seedAccount,
  seedEntitlement,
  seedSmeBinding,
  seedSplBinding,
  V1_MCP_BRIDGE_ADDRESS,
} from './helpers.js';
import { generateReachKeyPair, mintHomeReachAssertion } from './reach-helper.js';
import rustCnfJktFixture from '../test-fixtures/mcp-bridge-cnf-jkt-rust.json';

const FIXED_NOW_MS = 1_700_000_000_000;

describe('MCP bridge token endpoint', () => {
  let fakeZone;
  beforeEach(async () => {
    await resetDb();
    fakeZone = installFakeSolstoneMeZone();
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it('returns the exact v1 response and an EdDSA JWT verifiable from the published JWKS', async () => {
    const nowMs = FIXED_NOW_MS + 789;
    const nowSeconds = Math.floor(nowMs / 1000);
    vi.spyOn(Date, 'now').mockReturnValue(nowMs);
    const env = makeTestEnv();
    const input = await validInput();
    input.bridge_id = 'request-must-not-control-bridge';
    input.bridge_addresses = ['127.0.0.1'];
    const account = await seedBoundAccount(env, input.instance_id);

    const response = await fetchBridge(input, env);
    expect(response.status).toBe(200);
    expect(response.headers.get('Cache-Control')).toBe('no-store');
    const body = await response.json();
    expect(Object.keys(body)).toEqual([
      'token',
      'token_type',
      'expires_in',
      'expires_at',
      'instance_id',
      'hostname',
      'bridge_id',
      'bridge_addresses',
    ]);
    expect(body.token_type).toBe('Bearer');
    expect(body.expires_in).toBe(600);
    expect(body.expires_at).toBe(new Date((nowSeconds + 600) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z'));
    expect(body.instance_id).toBe(input.instance_id);
    expect(body.hostname).toMatch(/^[a-z2-7]{8}\.solstone\.me$/);
    expect(body.bridge_id).toBe(env.MCP_BRIDGE_ID);
    expect(body.bridge_addresses).toEqual([V1_MCP_BRIDGE_ADDRESS]);
    expect(body.bridge_id).not.toBe(input.bridge_id);
    expect(body.bridge_addresses).not.toEqual(input.bridge_addresses);
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    expect(await rowCount('mcp_bridge_bindings')).toBe(1);
    await expect(workerEnv.DB.prepare(
      'SELECT account_id, instance_id FROM mcp_bridge_bindings WHERE account_id = ?'
    ).bind(account.accountId).first()).resolves.toEqual({
      account_id: account.accountId,
      instance_id: input.instance_id,
    });

    const jwksResponse = await fetchJwks(env);
    expect(jwksResponse.status).toBe(200);
    expect(jwksResponse.headers.get('Cache-Control')).toBe('public, max-age=300');
    const jwks = await jwksResponse.json();
    expect(jwks).toEqual({ keys: [{
      kty: 'OKP', crv: 'Ed25519', x: expect.any(String),
      kid: env.MCP_BRIDGE_TOKEN_KID, use: 'sig', alg: 'EdDSA',
    }] });
    expect(jwks.keys[0]).not.toHaveProperty('d');
    const publicKey = await importJWK(jwks.keys[0], 'EdDSA');
    const verified = await jwtVerify(body.token, publicKey, {
      issuer: 'services.solstone.app',
      audience: env.MCP_BRIDGE_ID,
      algorithms: ['EdDSA'],
      typ: 'JWT',
      currentDate: new Date(nowMs),
    });
    expect(decodeProtectedHeader(body.token)).toEqual({
      alg: 'EdDSA', typ: 'JWT', kid: env.MCP_BRIDGE_TOKEN_KID,
    });
    expect(verified.payload).toEqual({
      iss: 'services.solstone.app',
      aud: env.MCP_BRIDGE_ID,
      sub: `home:${input.instance_id}`,
      hostname: body.hostname,
      cnf: { jwk: input.cnf_jwk },
      iat: nowSeconds,
      exp: nowSeconds + 600,
    });
    expect(verified.payload.exp - verified.payload.iat).toBe(body.expires_in);
    expect(body.expires_at).toBe(new Date(verified.payload.exp * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z'));
    expect(verified.payload).not.toHaveProperty('scope');
    expect(verified.payload).not.toHaveProperty('cnf_jwk');
  });

  it('repeats a live binding without consuming another random label', async () => {
    const env = makeTestEnv();
    const input = await validInput();
    await seedBoundAccount(env, input.instance_id);
    const rng = vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.set([0, 1, 2, 3, 4]);
      return bytes;
    });

    const first = await responseBody(await fetchBridge(input, env));
    const second = await responseBody(await fetchBridge(input, env));

    expect(first.hostname).toBe('aaaqeaye.solstone.me');
    expect(second.hostname).toBe(first.hostname);
    expect(rng).toHaveBeenCalledTimes(1);
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    expect(await rowCount('mcp_bridge_bindings')).toBe(1);
  });

  it('converges raced first mints on one hostname and rolls back the losing reservation', async () => {
    const { db, state } = countingBatchDb(workerEnv.DB);
    const env = makeTestEnv({ DB: db });
    const input = await validInput();
    await seedBoundAccount(env, input.instance_id);
    vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.set([0, 1, 2, 3, 4]);
      return bytes;
    });

    const [left, right] = await Promise.all([
      fetchBridge(input, env),
      fetchBridge(input, env),
    ]);
    const statuses = [left.status, right.status].sort();
    expect(statuses).toEqual([200, 503]);
    const okResponse = left.status === 200 ? left : right;
    const okBody = await okResponse.json();
    const subsequent = await fetchBridge(input, env);
    const subsequentBody = await responseBody(subsequent);

    expect(subsequentBody.hostname).toBe(okBody.hostname);
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    expect(await rowCount('mcp_bridge_bindings')).toBe(1);
  });

  it('derives the bridge hostname from random bytes alone, independent of account, instance, CA key, PoP key, or clock', async () => {
    const fixedBytes = new Uint8Array([1, 2, 3, 4, 5]);
    const expectedHostname = `${labelFromRandomBytes(fixedBytes)}.solstone.me`;
    const hostnames = [];

    for (const [email, nowMs] of [
      ['randomness-one@example.com', FIXED_NOW_MS],
      ['randomness-two@example.com', FIXED_NOW_MS + 60_000],
    ]) {
      await resetDb();
      const clock = vi.spyOn(Date, 'now').mockReturnValue(nowMs);
      const input = await validInput();
      const env = makeTestEnv();
      await seedBoundAccount(env, input.instance_id, email);
      const rng = vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
        bytes.set(fixedBytes);
        return bytes;
      });

      hostnames.push((await responseBody(await fetchBridge(input, env))).hostname);
      rng.mockRestore();
      clock.mockRestore();
    }

    expect(hostnames).toEqual([expectedHostname, expectedHostname]);

    await resetDb();
    const changedBytes = new Uint8Array([5, 4, 3, 2, 1]);
    const clock = vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS + 120_000);
    const input = await validInput();
    const env = makeTestEnv();
    await seedBoundAccount(env, input.instance_id, 'randomness-three@example.com');
    const rng = vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.set(changedBytes);
      return bytes;
    });

    await expect(responseBody(await fetchBridge(input, env))).resolves.toMatchObject({
      hostname: `${labelFromRandomBytes(changedBytes)}.solstone.me`,
    });
    expect(labelFromRandomBytes(changedBytes)).not.toBe(labelFromRandomBytes(fixedBytes));
  });

  it('uses all five random bytes, retries a permanent-label collision, and bounds collisions', async () => {
    expect(labelFromRandomBytes(new Uint8Array([0, 0, 0, 0, 0]))).toBe('aaaaaaaa');
    expect(labelFromRandomBytes(new Uint8Array([0, 0, 0, 0, 1]))).toBe('aaaaaaab');
    expect(labelFromRandomBytes(new Uint8Array([255, 255, 255, 255, 255]))).toBe('77777777');

    const env = makeTestEnv();
    const input = await validInput();
    await seedBoundAccount(env, input.instance_id);
    await workerEnv.DB.prepare(
      'INSERT INTO mcp_bridge_hostname_ledger (label, created_at) VALUES (?, ?)'
    ).bind('aaaaaaaa', 1).run();
    const values = [new Uint8Array(5), new Uint8Array([255, 255, 255, 255, 255])];
    vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.set(values.shift() || new Uint8Array([255, 255, 255, 255, 255]));
      return bytes;
    });

    await expect(responseBody(await fetchBridge(input, env))).resolves.toMatchObject({
      hostname: '77777777.solstone.me',
    });
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(2);

    await resetDb();
    const exhausted = await validInput();
    await seedBoundAccount(env, exhausted.instance_id);
    await workerEnv.DB.prepare(
      'INSERT INTO mcp_bridge_hostname_ledger (label, created_at) VALUES (?, ?)'
    ).bind('aaaaaaaa', 1).run();
    vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.fill(0);
      return bytes;
    });
    await expectError(await fetchBridge(exhausted, env), 503, 'hostname_assignment_unavailable');
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    expect(await rowCount('mcp_bridge_bindings')).toBe(0);
  });

  it('fails closed for missing or ambiguous SME bindings, and before D1 for a derived-JID mismatch', async () => {
    const env = makeTestEnv();
    const absent = await validInput({ omitAcmeAccountUri: true });
    await expectError(await fetchBridge(absent, env), 401, 'invalid_token');
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();

    const ambiguous = await validInput({ omitAcmeAccountUri: true });
    await seedBoundAccount(env, ambiguous.instance_id, 'ambiguous-one@example.com');
    const other = await seedAccount({ email: 'ambiguous-two@example.com', testEnv: env });
    await seedSmeBinding({ accountId: other.accountId, instanceId: ambiguous.instance_id });
    await expectError(await fetchBridge(ambiguous, env), 401, 'invalid_token');
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();

    const bound = await validInput({ omitAcmeAccountUri: true });
    await seedBoundAccount(env, bound.instance_id, 'bound@example.com');
    const unbound = await validInput({ instanceId: bound.instance_id, omitAcmeAccountUri: true });
    await expectError(await fetchBridge(unbound, makeTestEnv({ DB: throwingDb() })), 401, 'invalid_token');
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
  });

  it('gates active deletion before allocation and permits the control account', async () => {
    const env = makeTestEnv();
    const deleting = await validInput({ omitAcmeAccountUri: true });
    const deletingAccount = await seedBoundAccount(env, deleting.instance_id, 'deleting@example.com');
    await activeDeletion(deletingAccount.accountId);
    const rng = vi.spyOn(crypto, 'getRandomValues');
    await expectError(await fetchBridge(deleting, env), 409, 'deletion_in_progress');
    expect(rng).not.toHaveBeenCalled();
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();

    const control = await validInput();
    await seedBoundAccount(env, control.instance_id, 'control@example.com');
    await expect(responseBody(await fetchBridge(control, env))).resolves.toMatchObject({
      hostname: expect.stringMatching(/\.solstone\.me$/),
    });
  });

  it('never reuses a retired label after its live binding is deleted', async () => {
    const env = makeTestEnv();
    const first = await validInput();
    const later = await validInput();
    const firstAccount = await seedBoundAccount(env, first.instance_id, 'retired-label@example.com');
    const values = [new Uint8Array(5), new Uint8Array([255, 255, 255, 255, 255])];
    vi.spyOn(crypto, 'getRandomValues').mockImplementation((bytes) => {
      bytes.set(values.shift() || new Uint8Array([255, 255, 255, 255, 255]));
      return bytes;
    });
    await expect(responseBody(await fetchBridge(first, env))).resolves.toMatchObject({
      hostname: 'aaaaaaaa.solstone.me',
    });
    await workerEnv.DB.prepare('DELETE FROM mcp_bridge_bindings WHERE account_id = ?').bind(firstAccount.accountId).run();
    expect(await rowCount('mcp_bridge_bindings')).toBe(0);
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);

    await seedBoundAccount(env, later.instance_id, 'later-label@example.com');
    await expect(responseBody(await fetchBridge(later, env))).resolves.toMatchObject({
      hostname: '77777777.solstone.me',
    });
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(2);
  });

  it('rejects both directions of reach assertion scope confusion', async () => {
    const env = makeTestEnv({ DB: throwingDb() });
    const pushScope = await validInput({ scope: 'push.relay.enroll', omitAcmeAccountUri: true });
    await expectError(await fetchBridge(pushScope, env), 401, 'invalid_token');
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();

    const mcpScope = await validInput({ omitAcmeAccountUri: true });
    const response = await worker.fetch(new Request('https://services.solstone.app/reach/push/relay-token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        instance_id: mcpScope.instance_id,
        assertion: mcpScope.assertion,
        ca_pubkey: mcpScope.ca_pubkey,
      }),
    }), env);
    await expectError(response, 401, 'invalid_token');
  });

  it('rejects malformed request inputs and private or noncanonical confirmation JWKs before D1', async () => {
    const env = makeTestEnv({ DB: throwingDb() });
    await expectError(await worker.fetch(new Request('https://services.solstone.app/reach/mcp/bridge-token', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{',
    }), env), 400, 'invalid_input');

    const valid = await validInput({ omitAcmeAccountUri: true });
    const cases = [
      { ...valid, ca_pubkey: `${valid.ca_pubkey}\n` },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, x: `${valid.cnf_jwk.x}=` } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, x: base64UrlEncode(new Uint8Array(31)) } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, x: base64UrlEncode(new Uint8Array(33)) } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, d: 'private' } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, kty: 'EC' } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, crv: 'X25519' } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, alg: 'ES256' } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, use: 'enc' } },
      { ...valid, cnf_jwk: { ...valid.cnf_jwk, key_ops: ['sign'] } },
    ];
    for (const input of cases) await expectError(await fetchBridge(input, env), 400, 'invalid_input');
    await expectError(await fetchBridge({ ...valid, instance_id: '00000000-0000-8000-8000-000000000000' }, env), 401, 'invalid_token');
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
  });

  it('rejects wrong request types, non-P-256 keys, and every home-reach assertion boundary', async () => {
    const env = makeTestEnv({ DB: throwingDb() });
    const valid = await validInput({ omitAcmeAccountUri: true });
    const missingCnf = { ...valid };
    delete missingCnf.cnf_jwk;
    for (const body of [
      null,
      [],
      { ...valid, instance_id: 1 },
      { ...valid, assertion: 1 },
      { ...valid, ca_pubkey: 1 },
      missingCnf,
    ]) {
      await expectError(await fetchBridge(body, env), 400, 'invalid_input');
    }
    const p384 = await generateKeyPair('ES384', { extractable: true });
    await expectError(await fetchBridge({ ...valid, ca_pubkey: await exportSPKI(p384.publicKey) }, env), 400, 'invalid_input');

    const now = Math.floor(Date.now() / 1000);
    const assertionCases = [
      await validInput({ header: { typ: 'other' }, omitAcmeAccountUri: true }),
      await validInput({ claims: { iss: 'home:other' }, omitAcmeAccountUri: true }),
      await validInput({ claims: { aud: 'other' }, omitAcmeAccountUri: true }),
      await validInput({ claims: { instance_id: 'other' }, omitAcmeAccountUri: true }),
      await validInput({ claims: { exp: now - 1 }, omitAcmeAccountUri: true }),
      await validInput({ claims: { iat: now + 120, exp: now + 240 }, omitAcmeAccountUri: true }),
    ];
    const badSignature = await validInput({ omitAcmeAccountUri: true });
    const [header, payload, signature] = badSignature.assertion.split('.');
    badSignature.assertion = `${header}.${payload}.${signature[0] === 'a' ? 'b' : 'a'}${signature.slice(1)}`;
    assertionCases.push(badSignature);
    for (const body of assertionCases) await expectError(await fetchBridge(body, env), 401, 'invalid_token');
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
  });

  it('returns typed no-store 503s for configuration, D1, assignment, signing, and JWKS failures', async () => {
    const inputNoUri = await validInput({ omitAcmeAccountUri: true });
    for (const overrides of [
      { MCP_BRIDGE_TOKEN_PRIVATE_KEY: '' },
      { MCP_BRIDGE_TOKEN_PRIVATE_KEY: 'not a private key' },
      { MCP_BRIDGE_TOKEN_KID: '' },
      { MCP_BRIDGE_ID: '' },
      { MCP_BRIDGE_ADDRESSES: '' },
      { MCP_BRIDGE_ADDRESSES: 'not-an-address' },
    ]) {
      await expectError(await fetchBridge(inputNoUri, makeTestEnv(overrides)), 503, 'bridge_configuration_unavailable');
    }
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    await expectError(await fetchBridge(inputNoUri, makeTestEnv({ DB: throwingDb() })), 503, 'binding_lookup_unavailable');
    expect(fakeZone.fetchSpy).not.toHaveBeenCalled();

    const input = await validInput();
    const env = makeTestEnv();
    await seedBoundAccount(env, input.instance_id);
    const failingBatchDb = {
      prepare: (...args) => env.DB.prepare(...args),
      batch() { throw new Error('assignment failed'); },
    };
    await expectError(await fetchBridge(input, makeTestEnv({ DB: failingBatchDb })), 503, 'hostname_assignment_unavailable');
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);

    const signing = vi.spyOn(SignJWT.prototype, 'sign').mockRejectedValue(new Error('signing failed'));
    await expectError(await fetchBridge(input, env), 503, 'token_mint_unavailable');
    expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    signing.mockRestore();
    await expect(responseBody(await fetchBridge(input, env))).resolves.toMatchObject({
      hostname: expect.stringMatching(/\.solstone\.me$/),
    });

    const exportKey = vi.spyOn(crypto.subtle, 'exportKey').mockRejectedValue(new Error('public derivation failed'));
    await expectError(await fetchJwks(env), 503, 'jwks_unavailable');
    exportKey.mockRestore();
  });

  it('does not log assertion, CA key, token, or signing key material', async () => {
    const env = makeTestEnv();
    const input = await validInput();
    await seedBoundAccount(env, input.instance_id);
    const spy = installConsoleSpy();
    const body = await responseBody(await fetchBridge(input, env));

    spy.assertNoSecrets([
      input.assertion,
      input.ca_pubkey,
      body.token,
      env.MCP_BRIDGE_TOKEN_PRIVATE_KEY,
    ]);
    spy.restore();
  });

  describe('the paid-service gate', () => {
    const NOW_MS = FIXED_NOW_MS;
    const NOW_SECONDS = Math.floor(NOW_MS / 1000);
    const DAY = 86400;

    beforeEach(() => {
      vi.spyOn(Date, 'now').mockReturnValue(NOW_MS);
    });

    // The bound the gate exists to keep: a refusal must leave no trace. The hostname
    // ledger is permanent and never reuses a label, so one row written on a refused
    // request is one label burned forever.
    async function expectRefusedWithoutWriting(input, env, status, error) {
      const initialCalls = fakeZone.fetchSpy.mock.calls.length;
      const rng = vi.spyOn(crypto, 'getRandomValues');
      await expectError(await fetchBridge(input, env), status, error);
      expect(rng).not.toHaveBeenCalled();
      rng.mockRestore();
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
      expect(await rowCount('mcp_bridge_bindings')).toBe(0);
      expect(fakeZone.fetchSpy).toHaveBeenCalledTimes(initialCalls);
    }

    it('refuses an owner who consented but holds no entitlement, before any label is allocated', async () => {
      const env = makeTestEnv();
      const input = await validInput({ omitAcmeAccountUri: true });
      await seedBoundAccount(env, input.instance_id, 'unpaid@example.com', null);
      await expectRefusedWithoutWriting(input, env, 402, 'needs_subscription');
    });

    it('refuses lapsed and canceled entitlements the same way', async () => {
      for (const status of ['lapsed', 'canceled']) {
        await resetDb();
        const env = makeTestEnv();
        const input = await validInput({ omitAcmeAccountUri: true });
        await seedBoundAccount(env, input.instance_id, `${status}@example.com`, { status, source: 'stripe' });
        await expectRefusedWithoutWriting(input, env, 402, 'needs_subscription');
      }
    });

    it('does not let another service open the connector: a private-network subscription is not an entitlement', async () => {
      const env = makeTestEnv();
      const input = await validInput({ omitAcmeAccountUri: true });
      const account = await seedBoundAccount(env, input.instance_id, 'other-service@example.com', null);
      for (const service of ['spl_hosted', 'spb_hosted', 'spp_hosted']) {
        await seedEntitlement({ accountId: account.accountId, service, status: 'active' });
      }
      await expectRefusedWithoutWriting(input, env, 402, 'needs_subscription');
    });

    it('never reads the private-network binding: an spl-bound, spl-entitled instance gets no token', async () => {
      const env = makeTestEnv();
      const input = await validInput({ omitAcmeAccountUri: true });
      const account = await seedAccount({ email: 'spl-only@example.com', testEnv: env });
      await seedSplBinding({ accountId: account.accountId, instanceId: input.instance_id });
      await seedEntitlement({ accountId: account.accountId, service: 'spl_hosted', status: 'active' });
      await expectRefusedWithoutWriting(input, env, 401, 'invalid_token');
    });

    it('entitles active paid and complimentary scout rows', async () => {
      for (const [email, entitlement] of [
        ['paid@example.com', { status: 'active', source: 'stripe', currentPeriodEnd: NOW_SECONDS + 30 * DAY }],
        ['scout@example.com', { status: 'active', source: 'comp', currentPeriodEnd: null }],
      ]) {
        await resetDb();
        const env = makeTestEnv();
        const input = await validInput();
        await seedBoundAccount(env, input.instance_id, email, entitlement);
        await expect(responseBody(await fetchBridge(input, env))).resolves.toMatchObject({
          hostname: expect.stringMatching(/\.solstone\.me$/),
        });
      }
    });

    it('keeps minting through the 14-day payment-failure grace and refuses after it', async () => {
      const env = makeTestEnv();
      const within = await validInput();
      await seedBoundAccount(env, within.instance_id, 'grace-within@example.com', {
        status: 'past_due', source: 'stripe', currentPeriodEnd: NOW_SECONDS - 13 * DAY,
      });
      await expect(responseBody(await fetchBridge(within, env))).resolves.toMatchObject({
        hostname: expect.stringMatching(/\.solstone\.me$/),
      });

      await resetDb();
      const past = await validInput({ omitAcmeAccountUri: true });
      await seedBoundAccount(env, past.instance_id, 'grace-past@example.com', {
        status: 'past_due', source: 'stripe', currentPeriodEnd: NOW_SECONDS - 15 * DAY,
      });
      await expectRefusedWithoutWriting(past, env, 402, 'needs_subscription');
    });

    it('a lapse refuses the mint but keeps the hostname, so resubscribing restores the same address', async () => {
      const env = makeTestEnv();
      const input = await validInput();
      const account = await seedBoundAccount(env, input.instance_id, 'resubscribe@example.com');
      const first = await responseBody(await fetchBridge(input, env));
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);

      await seedEntitlement({ accountId: account.accountId, service: 'sme_hosted', status: 'lapsed' });
      await expectError(await fetchBridge(input, env), 402, 'needs_subscription');
      expect(await rowCount('mcp_bridge_bindings')).toBe(1);
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);

      await seedEntitlement({ accountId: account.accountId, service: 'sme_hosted', status: 'active' });
      const again = await responseBody(await fetchBridge(input, env));
      expect(again.hostname).toBe(first.hostname);
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(1);
    });

    it('returns a typed 503, writing nothing, when the entitlement read fails', async () => {
      const env = makeTestEnv();
      const input = await validInput({ omitAcmeAccountUri: true });
      await seedBoundAccount(env, input.instance_id);
      const failingEntitlementDb = {
        prepare: (sql, ...rest) => {
          if (/FROM entitlements/.test(sql)) throw new Error('D1_ERROR: network connection lost');
          return env.DB.prepare(sql, ...rest);
        },
        batch: (...args) => env.DB.batch(...args),
      };
      const rng = vi.spyOn(crypto, 'getRandomValues');
      await expectError(await fetchBridge(input, makeTestEnv({ DB: failingEntitlementDb })), 503, 'entitlement_lookup_unavailable');
      expect(rng).not.toHaveBeenCalled();
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('still refuses an active deletion before the entitlement question is asked', async () => {
      const env = makeTestEnv();
      const input = await validInput({ omitAcmeAccountUri: true });
      const account = await seedBoundAccount(env, input.instance_id, 'deleting-unpaid@example.com', null);
      await activeDeletion(account.accountId);
      await expectRefusedWithoutWriting(input, env, 409, 'deletion_in_progress');
    });
  });

  describe('the break-glass stop', () => {
    it('answers 503 before touching D1 or the request body when MCP_BRIDGE_TOKEN_DISABLED is exactly "true"', async () => {
      const input = await validInput({ omitAcmeAccountUri: true });
      const response = await fetchBridge(input, makeTestEnv({ DB: throwingDb(), MCP_BRIDGE_TOKEN_DISABLED: 'true' }));
      await expectError(response, 503, 'bridge_token_disabled');
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('ignores every other value, so a stray setting cannot dark the route', async () => {
      const env = makeTestEnv({ MCP_BRIDGE_TOKEN_DISABLED: 'TRUE' });
      const input = await validInput();
      await seedBoundAccount(env, input.instance_id);
      for (const value of ['TRUE', '1', 'yes', 'false', '']) {
        const response = await fetchBridge(input, makeTestEnv({ MCP_BRIDGE_TOKEN_DISABLED: value }));
        expect(response.status).toBe(200);
      }
    });
  });

  describe('cnf_jkt key binding', () => {
    const VECTORS = [
      {
        name: 'RFC 8037 Appendix A.3',
        x: '11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo',
        jkt: 'kPrK_qmxVWaYVA9wwBF6Iuo3vVzz7TxHCTwXBygrS4k',
      },
      {
        name: 'historical bridge fixture PoP key',
        x: 'AsjOOYUMUDDGYVvf2a02SDEXab1H9W3Zvc4WXzymL4c',
        jkt: 'CZbYYt_dBktNcEfOmpeVoe3Q35dI7Dd65Ab4fQyHZ5I',
      },
      {
        name: 'hyphen-bearing Ed25519 key',
        x: 'WAnp_vbc7Fjw8uOw1n6YgKEZV-CDrOhYNcO2yPuva30',
        jkt: 'qfvIXA7k3YuuJsjtpSKNA2714HjzM-P52zw5bKl-S80',
      },
    ];
    const ACCOUNT_URI = 'https://acme-v02.api.letsencrypt.org/acme/acct/123456';
    const OTHER_URI = 'https://acme-v02.api.letsencrypt.org/acme/acct/000789';

    async function signedRequestForKey({
      home,
      cnfJwk,
      claims = {},
      omitAcmeAccountUri = false,
      extraBody = {},
    }) {
      const assertionClaims = { scope: 'mcp.bridge.register', ...claims };
      if (!omitAcmeAccountUri && !Object.hasOwn(claims, 'acme_account_uri')) {
        assertionClaims.acme_account_uri = ACCOUNT_URI;
      }
      return {
        instance_id: home.instanceId,
        assertion: await mintHomeReachAssertion({
          instanceId: home.instanceId,
          privateKey: home.privateKey,
          claims: assertionClaims,
        }),
        ca_pubkey: home.publicKeyPem,
        cnf_jwk: cnfJwk,
        ...extraBody,
      };
    }

    async function readRefusedAt(accountId, instanceId) {
      const row = await workerEnv.DB.prepare(
        'SELECT journal_update_refused_at FROM sme_bindings WHERE account_id = ? AND instance_id = ?'
      ).bind(accountId, instanceId).first();
      return row?.journal_update_refused_at ?? null;
    }

    it('accepts matching RFC 7638 vectors (including optional JWK metadata) and omits cnf_jkt from minted JWT', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      for (const required of [undefined, 'false', 'true']) {
        for (const vector of VECTORS) {
          await resetDb();
          fakeZone.restore();
          fakeZone = installFakeSolstoneMeZone();
          const env = makeTestEnv(required === undefined ? {} : { MCP_BRIDGE_CNF_JKT_REQUIRED: required });
          const home = await generateReachKeyPair();
          await seedBoundAccount(env, home.instanceId, `${vector.x.slice(0, 8)}@example.com`);
          const cnfJwk = {
            kty: 'OKP',
            crv: 'Ed25519',
            x: vector.x,
            alg: 'EdDSA',
            use: 'sig',
            key_ops: ['verify'],
          };
          const input = await signedRequestForKey({ home, cnfJwk, claims: { cnf_jkt: vector.jkt } });
          const body = await responseBody(await fetchBridge(input, env));
          const jwks = await (await fetchJwks(env)).json();
          const verifyKey = await importJWK(jwks.keys[0], 'EdDSA');
          const { payload } = await jwtVerify(body.token, verifyKey, {
            issuer: 'services.solstone.app',
            audience: env.MCP_BRIDGE_ID,
            currentDate: new Date(FIXED_NOW_MS),
          });
          expect(payload.cnf).toEqual({ jwk: { kty: 'OKP', crv: 'Ed25519', x: vector.x } });
          expect(payload).not.toHaveProperty('cnf_jkt');
        }
      }
    });

    it('still refuses 426 when MCP_BRIDGE_CNF_JKT_REQUIRED is "true", cnf_jkt matches, and acme_account_uri is omitted', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });
      const home = await generateReachKeyPair();
      const account = await seedBoundAccount(env, home.instanceId);
      const vector = VECTORS[0];
      const input = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: vector.x },
        claims: { cnf_jkt: vector.jkt },
        omitAcmeAccountUri: true,
      });
      await expectError(await fetchBridge(input, env), 426, 'journal_update_required');
      expect(await readRefusedAt(account.accountId, home.instanceId)).toBe(FIXED_NOW_MS);
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('rejects mismatched cnf_jkt with 401 before signing material, D1, or DNS in both modes', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const input = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[1].x },
        claims: { cnf_jkt: VECTORS[0].jkt },
      });
      for (const required of [undefined, 'false', 'true']) {
        const env = makeTestEnv({
          DB: throwingDb(),
          MCP_BRIDGE_TOKEN_PRIVATE_KEY: '',
          ...(required === undefined ? {} : { MCP_BRIDGE_CNF_JKT_REQUIRED: required }),
        });
        await expectError(await fetchBridge(input, env), 401, 'invalid_token');
      }
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('rejects malformed cnf_jkt (including non-canonical trailing padding bits on matching thumbprint) with 400 before signing material or D1', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const rfcVector = VECTORS[0];
      // Trailing base64url char 'k' (36 = 0b100100) flipped to 'l' (37 = 0b100101):
      // decodes to the identical 32 SHA-256 bytes, only the 2 unused padding bits differ.
      const dirtyPaddingMatch = `${rfcVector.jkt.slice(0, 42)}l`;
      const malformedValues = [
        null,
        '',
        123,
        true,
        {},
        rfcVector.jkt.slice(0, 42),
        `${rfcVector.jkt}A`,
        `${rfcVector.jkt}=`,
        `${rfcVector.jkt.slice(0, 42)}+`,
        dirtyPaddingMatch,
      ];
      for (const bad of malformedValues) {
        const input = await signedRequestForKey({
          home,
          cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: rfcVector.x },
          claims: { cnf_jkt: bad },
        });
        for (const required of [undefined, 'false', 'true']) {
          const env = makeTestEnv({
            DB: throwingDb(),
            MCP_BRIDGE_TOKEN_PRIVATE_KEY: '',
            ...(required === undefined ? {} : { MCP_BRIDGE_CNF_JKT_REQUIRED: required }),
          });
          await expectError(await fetchBridge(input, env), 400, 'invalid_input');
        }
      }
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('ignores unsigned body.cnf_jkt', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });
      await seedBoundAccount(env, home.instanceId);

      const omittedClaim = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        extraBody: { cnf_jkt: VECTORS[0].jkt },
      });
      await expectError(await fetchBridge(omittedClaim, env), 426, 'journal_update_required');

      const mismatchedClaim = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { cnf_jkt: VECTORS[1].jkt },
        extraBody: { cnf_jkt: VECTORS[0].jkt },
      });
      for (const required of ['false', 'true']) {
        await expectError(
          await fetchBridge(mismatchedClaim, makeTestEnv({ DB: throwingDb(), MCP_BRIDGE_CNF_JKT_REQUIRED: required })),
          401,
          'invalid_token',
        );
      }
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('orders missing-cnf_jkt 426 after binding (401), deletion (409), and entitlement (402) without burning labels or DNS', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });

      // 401 unbound
      const unbound = await validInput();
      await expectError(await fetchBridge(unbound, env), 401, 'invalid_token');

      // 409 active deletion (refused_at stays NULL)
      const deleting = await validInput();
      const deletingAccount = await seedBoundAccount(env, deleting.instance_id, 'del@example.com');
      await activeDeletion(deletingAccount.accountId);
      await expectError(await fetchBridge(deleting, env), 409, 'deletion_in_progress');
      expect(await readRefusedAt(deletingAccount.accountId, deleting.instance_id)).toBeNull();

      // 402 unpaid (refused_at stays NULL)
      const unpaid = await validInput();
      const unpaidAccount = await seedBoundAccount(env, unpaid.instance_id, 'unpaid@example.com', null);
      await expectError(await fetchBridge(unpaid, env), 402, 'needs_subscription');
      expect(await readRefusedAt(unpaidAccount.accountId, unpaid.instance_id)).toBeNull();

      // 426 bound + entitled (stamps refused_at, burns no label, writes no DNS)
      const entitled = await validInput();
      const entitledAccount = await seedBoundAccount(env, entitled.instance_id, 'paid@example.com');
      await expectError(await fetchBridge(entitled, env), 426, 'journal_update_required');
      expect(await readRefusedAt(entitledAccount.accountId, entitled.instance_id)).toBe(FIXED_NOW_MS);
      expect(await rowCount('mcp_bridge_hostname_ledger')).toBe(0);
      expect(await rowCount('mcp_bridge_bindings')).toBe(0);
      expect(fakeZone.fetchSpy).not.toHaveBeenCalled();
    });

    it('refuses already-pinned renewals and acme_account_replace requests omitting cnf_jkt with 426 when enforced', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const compatEnv = makeTestEnv();
      const account = await seedBoundAccount(compatEnv, home.instanceId);
      const firstInput = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { cnf_jkt: VECTORS[0].jkt, acme_account_uri: ACCOUNT_URI },
      });
      await responseBody(await fetchBridge(firstInput, compatEnv));

      // Mark DNS verified so a renewal would otherwise take the fast path.
      await workerEnv.DB.prepare(
        "UPDATE mcp_bridge_bindings SET dns_verification_state = 'verified', dns_verified_at = ? WHERE account_id = ?"
      ).bind(FIXED_NOW_MS, account.accountId).run();
      const dnsCallsBefore = fakeZone.fetchSpy.mock.calls.length;

      const enforcedEnv = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });

      // Legacy fast-path renewal omitting cnf_jkt -> 426
      const renewalNoJkt = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { acme_account_uri: ACCOUNT_URI },
      });
      await expectError(await fetchBridge(renewalNoJkt, enforcedEnv), 426, 'journal_update_required');
      expect(await readRefusedAt(account.accountId, home.instanceId)).toBe(FIXED_NOW_MS);

      // Legacy acme_account_replace omitting cnf_jkt -> 426, pin unchanged
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS + 5_000);
      const replaceNoJkt = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { acme_account_uri: OTHER_URI, acme_account_replace: true },
      });
      await expectError(await fetchBridge(replaceNoJkt, enforcedEnv), 426, 'journal_update_required');
      expect(await readRefusedAt(account.accountId, home.instanceId)).toBe(FIXED_NOW_MS + 5_000);

      const binding = await workerEnv.DB.prepare(
        'SELECT acme_account_uri FROM mcp_bridge_bindings WHERE account_id = ? AND instance_id = ?'
      ).bind(account.accountId, home.instanceId).first();
      expect(binding.acme_account_uri).toBe(ACCOUNT_URI);
      expect(fakeZone.fetchSpy).toHaveBeenCalledTimes(dnsCallsBefore);
    });

    it('enforces cnf_jkt presence only when MCP_BRIDGE_CNF_JKT_REQUIRED is exact string "true"', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const env = makeTestEnv();
      const input = await validInput();
      await seedBoundAccount(env, input.instance_id);
      for (const value of [undefined, '', 'false', 'TRUE', '1', 'yes']) {
        const reqEnv = makeTestEnv(value === undefined ? {} : { MCP_BRIDGE_CNF_JKT_REQUIRED: value });
        const response = await fetchBridge(input, reqEnv);
        expect(response.status).toBe(200);
      }
      await expectError(
        await fetchBridge(input, makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' })),
        426,
        'journal_update_required',
      );
    });

    it('stamps journal_update_refused_at on 426 for missing cnf_jkt and clears it on subsequent valid cnf_jkt 200', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });
      const account = await seedBoundAccount(env, home.instanceId);

      const legacy = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[2].x },
      });
      await expectError(await fetchBridge(legacy, env), 426, 'journal_update_required');
      expect(await readRefusedAt(account.accountId, home.instanceId)).toBe(FIXED_NOW_MS);

      const updated = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[2].x },
        claims: { cnf_jkt: VECTORS[2].jkt },
      });
      await responseBody(await fetchBridge(updated, env));
      expect(await readRefusedAt(account.accountId, home.instanceId)).toBeNull();
    });

    it('does not log cnf_jkt, assertion, CA key, token, or signing key across 200, 400, and 401 paths', async () => {
      vi.spyOn(Date, 'now').mockReturnValue(FIXED_NOW_MS);
      const home = await generateReachKeyPair();
      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });
      await seedBoundAccount(env, home.instanceId);
      const spy = installConsoleSpy();

      const okInput = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { cnf_jkt: VECTORS[0].jkt },
      });
      const okBody = await responseBody(await fetchBridge(okInput, env));

      const badFormatInput = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
        claims: { cnf_jkt: `${VECTORS[0].jkt}=` },
      });
      await expectError(await fetchBridge(badFormatInput, env), 400, 'invalid_input');

      const mismatchInput = await signedRequestForKey({
        home,
        cnfJwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[1].x },
        claims: { cnf_jkt: VECTORS[2].jkt },
      });
      await expectError(await fetchBridge(mismatchInput, env), 401, 'invalid_token');

      spy.assertNoSecrets([
        VECTORS[0].jkt,
        VECTORS[2].jkt,
        okInput.assertion,
        badFormatInput.assertion,
        mismatchInput.assertion,
        home.publicKeyPem,
        okBody.token,
        env.MCP_BRIDGE_TOKEN_PRIVATE_KEY,
      ]);
      spy.restore();
    });

    it('accepts a real Rust-signed mcp.bridge.register fixture under enforcement and rejects a substituted cnf_jwk', async () => {
      // Captured by solstone-journal account_wire::tests::capture_mcp_bridge_cnf_jkt_fixture
      // at fixed clock 1700000000.
      vi.spyOn(Date, 'now').mockReturnValue(rustCnfJktFixture.clock_unix_seconds * 1000);
      expect(rustCnfJktFixture.ca_pubkey).toBeUndefined();
      expect(rustCnfJktFixture.request.ca_pubkey).not.toContain('PRIVATE KEY');

      const env = makeTestEnv({ MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' });
      await seedBoundAccount(env, rustCnfJktFixture.request.instance_id, 'rust-interop@example.com');

      const body = await responseBody(await fetchBridge(rustCnfJktFixture.request, env));
      const jwks = await (await fetchJwks(env)).json();
      const verifyKey = await importJWK(jwks.keys[0], 'EdDSA');
      const { payload } = await jwtVerify(body.token, verifyKey, {
        issuer: 'services.solstone.app',
        audience: env.MCP_BRIDGE_ID,
        currentDate: new Date(rustCnfJktFixture.clock_unix_seconds * 1000),
      });
      expect(payload.cnf).toEqual({ jwk: rustCnfJktFixture.request.cnf_jwk });
      expect(payload).not.toHaveProperty('cnf_jkt');

      const substituted = {
        ...rustCnfJktFixture.request,
        cnf_jwk: { kty: 'OKP', crv: 'Ed25519', x: VECTORS[0].x },
      };
      await expectError(
        await fetchBridge(substituted, makeTestEnv({ DB: throwingDb(), MCP_BRIDGE_CNF_JKT_REQUIRED: 'true' })),
        401,
        'invalid_token',
      );
    });
  });
});

async function validInput({ instanceId = null, scope = 'mcp.bridge.register', header = {}, claims = {}, omitAcmeAccountUri = false } = {}) {
  const home = await generateReachKeyPair();
  const assertionInstanceId = instanceId || home.instanceId;
  const { publicKey } = await generateKeyPair('EdDSA', { crv: 'Ed25519', extractable: true });
  const cnf_jwk = await exportJWK(publicKey);
  const assertionClaims = {
    scope,
    ...claims,
  };
  if (!omitAcmeAccountUri && !Object.hasOwn(claims, 'acme_account_uri')) {
    assertionClaims.acme_account_uri = 'https://acme-v02.api.letsencrypt.org/acme/acct/123456';
  }
  return {
    instance_id: assertionInstanceId,
    assertion: await mintHomeReachAssertion({
      instanceId: assertionInstanceId,
      privateKey: home.privateKey,
      header,
      claims: assertionClaims,
    }),
    ca_pubkey: home.publicKeyPem,
    cnf_jwk,
  };
}

// An owner who consented for this instance. `entitlement` is the sme_hosted row to
// seed (null seeds none), so a test states exactly what the gate is looking at.
async function seedBoundAccount(env, instanceId, email = 'mcp-bridge@example.com', entitlement = {}) {
  const account = await seedAccount({ email, testEnv: env });
  await seedSmeBinding({ accountId: account.accountId, instanceId });
  if (entitlement) {
    await seedEntitlement({ accountId: account.accountId, service: 'sme_hosted', ...entitlement });
  }
  return account;
}

async function fetchBridge(body, env) {
  const testEnv = {
    ...env,
    SOLSTONE_ME_ZONE_ID: env.SOLSTONE_ME_ZONE_ID ?? 'test-solstone-me-zone-id',
    SOLSTONE_ME_DNS_API_TOKEN: env.SOLSTONE_ME_DNS_API_TOKEN ?? 'test-solstone-me-dns-token',
  };
  const { response } = await fetchWithCtx(worker, new Request('https://services.solstone.app/reach/mcp/bridge-token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  }), testEnv);
  return response;
}

async function fetchJwks(env) {
  const { response } = await fetchWithCtx(
    worker,
    new Request('https://services.solstone.app/.well-known/jwks.json'),
    env,
  );
  return response;
}

async function responseBody(response) {
  expect(response.status).toBe(200);
  return response.json();
}

async function expectError(response, status, error) {
  expect(response.status).toBe(status);
  expect(response.headers.get('Cache-Control')).toBe('no-store');
  await expect(response.json()).resolves.toEqual({ error });
}

function throwingDb() {
  return { prepare() { throw new Error('unexpected D1 access'); } };
}

function countingBatchDb(realDb) {
  const state = { calls: 0 };
  return {
    db: {
      prepare: (...args) => realDb.prepare(...args),
      batch: (...args) => {
        state.calls += 1;
        return realDb.batch(...args);
      },
    },
    state,
  };
}

async function activeDeletion(accountId) {
  await workerEnv.DB.prepare(
    "INSERT INTO account_deletions (operation_id, account_id, phase, requested_at, cancellation_deadline_at, status_token_hash) VALUES (?, ?, 'frozen', 0, 1, 'status')"
  ).bind(crypto.randomUUID(), accountId).run();
}
