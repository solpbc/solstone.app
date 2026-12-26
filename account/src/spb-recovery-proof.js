// Browser-side only. This module performs no I/O. The caller clears its input
// after use and sends only the returned signature with the challenge ID.
export function recoveryKeyBytes(entered) {
  const bytes = [];
  for (const character of entered) {
    const ascii = /[０-９Ａ-Ｚａ-ｚ]/.test(character)
      ? String.fromCharCode(character.charCodeAt(0) - 0xfee0)
      : character;
    if (ascii.codePointAt(0) > 127) continue;
    const folded = ascii.toUpperCase().replace(/[IL]/g, '1').replace(/O/g, '0');
    if ('0123456789ABCDEFGHJKMNPQRSTVWXYZ'.includes(folded)) bytes.push(folded.charCodeAt(0));
  }
  const paper = Uint8Array.from(bytes);
  bytes.fill(0);
  return paper;
}

export async function signBackupErasure(entered, { account_id, instance_id, challenge }) {
  if (typeof entered !== 'string' || typeof account_id !== 'string' || typeof instance_id !== 'string'
      || !/^solstone\/spb\/erase\/v1\/[A-Za-z0-9_-]+$/.test(challenge)) throw new Error('invalid_challenge');
  const encoder = new TextEncoder();
  const paper = recoveryKeyBytes(entered);
  // RFC 8410 PrivateKeyInfo for an Ed25519 seed.
  const pkcs8 = new Uint8Array(48);
  pkcs8.set([48,46,2,1,0,48,5,6,3,43,101,112,4,34,4,32]);
  let seed;
  try {
    if (paper.length!==64) throw new Error('invalid_key');
    const input = await crypto.subtle.importKey('raw',paper,'HKDF',false,['deriveBits']);
    const info = encoder.encode(JSON.stringify(['Ed25519 signing seed',account_id,instance_id]));
    seed = new Uint8Array(await crypto.subtle.deriveBits({name:'HKDF',hash:'SHA-256',
      salt:encoder.encode('solstone/spb/recovery-proof/v1'),info},input,256));
    pkcs8.set(seed,16);
    const signer = await crypto.subtle.importKey('pkcs8',pkcs8,'Ed25519',false,['sign']);
    const signature = new Uint8Array(await crypto.subtle.sign('Ed25519',signer,encoder.encode(challenge)));
    return btoa(String.fromCharCode(...signature)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'');
  } finally {
    paper.fill(0);
    pkcs8.fill(0);
    seed?.fill(0);
  }
}
