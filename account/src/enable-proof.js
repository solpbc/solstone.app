// The journal mirror is core/contracts/service-enable-proof.json
import contract from '../protocol/service-enable-proof.json';
import { base64UrlDecode } from './crypto.js';
import { parseHomeReachCaPubkey, readHomeReachAssertion } from './reach.js';

const decoder = new TextDecoder();

export async function verifyServiceEnableProof(proof) {
  return await readServiceEnableProof(proof) != null;
}

// The claims of a proof that holds, or null.
export async function readServiceEnableProof({ assertion, caPubkey, instanceId, nonce, service }) {
  try {
    if (
      typeof assertion !== 'string' ||
      typeof caPubkey !== 'string' ||
      typeof instanceId !== 'string' ||
      typeof nonce !== 'string' ||
      typeof service !== 'string'
    ) {
      return null;
    }

    const ca = await parseHomeReachCaPubkey(caPubkey);
    if (!ca) return null;

    const parts = assertion.split('.');
    if (parts.length !== 3) return null;

    const header = JSON.parse(decoder.decode(base64UrlDecode(parts[0])));
    if (header?.alg !== contract.alg || header?.typ !== contract.typ) return null;

    const claims = await readHomeReachAssertion(
      assertion,
      ca.key,
      ca.spkiBytes,
      instanceId,
      contract.scope
    );
    if (!claims) return null;
    if (claims.aud !== contract.aud) return null;

    if (claims.service !== service || !contract.services.includes(service)) return null;
    if (claims.nonce !== nonce) return null;

    if (!Number.isSafeInteger(claims.iat) || !Number.isSafeInteger(claims.exp)) return null;

    const now = Math.floor(Date.now() / 1000);
    if (
      claims.exp <= now ||
      claims.iat > now + contract.clock_skew_seconds ||
      claims.exp <= claims.iat ||
      claims.exp - claims.iat > contract.lifetime_seconds
    ) {
      return null;
    }

    return claims;
  } catch {
    return null;
  }
}
