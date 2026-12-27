const pin = 'https://acme.example/account/1';
export const bindings = [{ label: 'liveaaaa', acme_account_uri: pin }];
export const ledger = ['liveaaaa', 'orphbbbb', 'orphaaaa'].map(label => ({ label }));
export const zone = [
  'solstone.me', '*.solstone.me', 'www.solstone.me', 'bridge.solstone.me',
  'unledger.solstone.me', 'liveaaaa.solstone.me', 'orphbbbb.solstone.me', 'orphaaaa.solstone.me',
].map(name => ({ name, type: 'A', content: '192.0.2.1', proxied: false, ttl: 60 }));
for (const label of ['liveaaaa', 'orphbbbb']) {
  zone.push({
    name: `${label}.solstone.me`, type: 'CAA', proxied: false, ttl: 60,
    data: { flags: 0, tag: 'issue', value: `letsencrypt.org; accounturi=${pin}; validationmethods=tls-alpn-01` },
  });
}
export const expectedOrphans = ['orphaaaa', 'orphbbbb'];
