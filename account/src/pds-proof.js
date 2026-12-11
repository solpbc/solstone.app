import { secp256k1 } from '@noble/curves/secp256k1.js';
import { p256 } from '@noble/curves/nist.js';
import { base58 } from '@scure/base';
import { base64UrlDecode } from './crypto.js';

export const PLC_DID = /^did:plc:[a-z2-7]{24}$/;
const utf8 = new TextDecoder('utf-8', { fatal: true });

export function verifiesControl(doc, did, hostname, attempt, proof, now) {
  if (!PLC_DID.test(did) || doc?.id !== did || typeof proof !== 'string') return false;
  try {
    const service = doc.service.find(s => s.id?.endsWith('#atproto_pds') && s.type === 'AtprotoPersonalDataServer');
    if (service?.serviceEndpoint !== 'https://' + hostname) return false;
    const method = doc.verificationMethod.find(m =>
      m.id?.endsWith('#atproto') && m.type === 'Multikey' && m.controller === did);
    if (!method?.publicKeyMultibase?.startsWith('z')) return false;
    const key = base58.decode(method.publicKeyMultibase.slice(1));
    if (key.length !== 35) return false;
    const parts = proof.split('.');
    if (parts.length !== 3) return false;
    const header = JSON.parse(utf8.decode(base64UrlDecode(parts[0])));
    const claims = JSON.parse(utf8.decode(base64UrlDecode(parts[1])));
    if (claims.iss !== did || claims.aud !== 'did:web:services.solstone.app:pds:' + attempt ||
        claims.lxm !== 'app.solstone.pds.claim' ||
        !Number.isSafeInteger(claims.iat) || !Number.isSafeInteger(claims.exp) ||
        claims.iat > now + 30 || claims.exp <= now || claims.exp <= claims.iat ||
        claims.exp - claims.iat > 120) return false;
    const curve = key[0] === 0xe7 && key[1] === 0x01 && header.alg === 'ES256K' ? secp256k1 :
      key[0] === 0x80 && key[1] === 0x24 && header.alg === 'ES256' ? p256 : null;
    if (!curve || header.crit || header.b64 !== undefined) return false;
    return curve.verify(base64UrlDecode(parts[2]), new TextEncoder().encode(parts[0] + '.' + parts[1]),
      key.subarray(2), { format: 'compact', prehash: true });
  } catch {
    return false;
  }
}

export async function readPlc(did) {
  if (!PLC_DID.test(did)) return null;
  const res = await fetch('https://plc.directory/' + did, {
    redirect: 'error', signal: AbortSignal.timeout(5000), cache: 'no-store',
  });
  if (!res.ok) throw new Error('PLC unavailable');
  return res.json();
}

export function preferredHandle(doc) {
  return doc.alsoKnownAs?.find(name => /^at:\/\/[a-z0-9.-]+$/i.test(name))?.slice(5).toLowerCase();
}

// Require the public DNS answer independently of the provider's control plane.
export async function checkTxt(handle, did) {
  const name = '_atproto.' + handle;
  const res = await fetch('https://cloudflare-dns.com/dns-query?type=TXT&name=' + encodeURIComponent(name), {
    headers: { accept: 'application/dns-json' }, redirect: 'error', signal: AbortSignal.timeout(5000),
  });
  if (!res.ok) return 'dns_unavailable';
  const dns = await res.json();
  if (dns.Status === 3) return 'dns_pending';
  if (dns.Status !== 0 || dns.TC) return 'dns_unavailable';
  const answers = dns.Answer ?? [];
  if (answers.length === 0) return 'dns_pending';
  const [row] = answers;
  if (answers.length !== 1 || row.type !== 16 ||
      row.name.toLowerCase().replace(/\.$/, '') !== name ||
      row.data !== '"did=' + did + '"') return 'dns_conflict';
  return null;
}
