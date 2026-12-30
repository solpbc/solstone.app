import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync,
  renameSync, rmSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { checkPolicy, handleRules } from './handles.mjs';
import {
  contractLocales,
  SITE_PRIVACY_ONLY_NOTICE,
  SITE_SOME_STEPS_NOTICE,
  siteNoticeLocales,
  termsLocales,
  withdrawalLocales,
} from './terms.mjs';

const root = fileURLToPath(new URL('.', import.meta.url));
const generated = join(root, 'generated');
const labels = join(root, '../account/policy/src/pds_labels.inc');
const manifest = join(root, 'generated.sha256.json');

function files(directory, prefix = '') {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const name = prefix + entry.name;
    return entry.isDirectory() ? files(join(directory, entry.name), name + '/') : [name];
  });
}

function snapshot() {
  const names = ['compiler.json', '../account/policy/src/pds_labels.inc', ...files(join(root, 'catalog'), 'catalog/'), ...files(generated, 'generated/')];
  const hashes = names.sort().map((name) => [
    name,
    createHash('sha256').update(readFileSync(join(root, name))).digest('hex'),
  ]);
  return JSON.stringify(Object.fromEntries(hashes), null, 2) + '\n';
}

function regenerate(channel = null) {
  const compiler = process.env.I18N_COMPILER;
  if (!compiler) throw new Error('Set I18N_COMPILER to the pinned i18n-catalog binary.');
  const pin = JSON.parse(readFileSync(join(root, 'compiler.json'), 'utf8'));
  const targetChannel = channel || pin.channel;
  if (targetChannel !== 'production' && targetChannel !== 'development') {
    throw new Error(`Unsupported channel: ${targetChannel}`);
  }
  const scratch = mkdtempSync(join(tmpdir(), 'website-catalog-'));
  const staging = mkdtempSync(join(root, '.generated-'));
  try {
    const output = join(scratch, 'output');
    const args = ['targets', join(root, 'catalog'), '--channel', targetChannel];
    if (targetChannel === 'development') args.push('--fallback-stale');
    args.push('--out', output);
    for (const target of pin.targets) args.push('--target', target);
    execFileSync(compiler, args, { stdio: 'inherit' });
    const esm = join(output, 'esm');
    for (const [bundle, admitted] of Object.entries(pin.bundles)) {
      const locales = readdirSync(join(esm, bundle)).filter((name) => name.endsWith('.ftl')).sort();
      const expected = admitted.map((locale) => locale + '.ftl').sort();
      if (targetChannel === 'production') {
        if (JSON.stringify(locales) !== JSON.stringify(expected)) {
          throw new Error(`Unexpected generated locales for ${bundle}: ${locales.join(', ')}`);
        }
      } else {
        for (const req of expected) {
          if (!locales.includes(req)) {
            throw new Error(`Missing required locale ${req} for ${bundle}: ${locales.join(', ')}`);
          }
        }
      }
    }
    const next = join(staging, 'next');
    mkdirSync(next);
    cpSync(esm, join(next, 'esm'), {
      recursive: true,
      filter: (file) => !file.endsWith('.ftl'),
    });
    const irFile = join(scratch, 'catalog.json');
    const irArgs = ['emit', join(root, 'catalog'), '--channel', targetChannel, '--out', irFile];
    if (targetChannel === 'development') irArgs.push('--fallback-stale');
    execFileSync(compiler, irArgs, { stdio: 'inherit' });
    const ir = JSON.parse(readFileSync(irFile, 'utf8'));
    const terms = termsLocales(ir);
    for (const { locale, have, need } of terms.partial) {
      console.warn(`${locale} has ${have} of ${need} Terms messages: its Terms page will be English.`);
    }
    const withdrawal = withdrawalLocales(ir, terms.complete);
    for (const { locale, have, need } of withdrawal.partial) {
      console.warn(`${locale} has ${have} of ${need} withdrawal messages: that step will be English.`);
    }
    const { cancel, checkout, renewal } = contractLocales(ir, terms.complete, withdrawal.complete);
    if (targetChannel === 'production') {
      // These steps run on the portal, so only its own languages can have them.
      for (const locale of [terms.complete, withdrawal.complete, cancel, checkout, renewal].flat()) {
        if (!pin.bundles.account.includes(locale)) throw new Error(`The portal does not serve ${locale}, but it has translated contract steps.`);
      }
    }
    const siteNotices = siteNoticeLocales(ir, {
      terms: terms.complete,
      withdrawal: withdrawal.complete,
      cancel,
      checkout,
    });
    for (const locale of siteNotices.missingPrivacyOnly) {
      console.warn(`${locale} has every portal contract step translated but lacks ${SITE_PRIVACY_ONLY_NOTICE}.`);
    }
    for (const locale of siteNotices.missingSomeSteps) {
      console.warn(`${locale} has translated portal contract steps but lacks ${SITE_SOME_STEPS_NOTICE}.`);
    }
    writeFileSync(join(next, 'terms-locales.mjs'),
      `export const TERMS_LOCALES = Object.freeze(${JSON.stringify(terms.complete)});\n`
      + `export const WITHDRAWAL_LOCALES = Object.freeze(${JSON.stringify(withdrawal.complete)});\n`
      + `export const CANCEL_LOCALES = Object.freeze(${JSON.stringify(cancel)});\n`
      + `export const CHECKOUT_LOCALES = Object.freeze(${JSON.stringify(checkout)});\n`
      + `export const RENEWAL_LOCALES = Object.freeze(${JSON.stringify(renewal)});\n`
      + `export const SITE_PRIVACY_ONLY_LOCALES = Object.freeze(${JSON.stringify(siteNotices.privacyOnly)});\n`
      + `export const SITE_SOME_STEPS_LOCALES = Object.freeze(${JSON.stringify(siteNotices.someSteps)});\n`);
    if (targetChannel === 'production') writeFileSync(labels, handleRules(ir, pin.bundles.account));
    const previous = join(staging, 'previous');
    if (existsSync(generated)) renameSync(generated, previous);
    try {
      renameSync(next, generated);
    } catch (error) {
      if (existsSync(previous)) renameSync(previous, generated);
      throw error;
    }
    if (targetChannel === 'production') {
      writeFileSync(manifest, snapshot());
    }
  } finally {
    rmSync(staging, { recursive: true, force: true });
    rmSync(scratch, { recursive: true, force: true });
  }
}

switch (process.argv[2]) {
  case '--write': {
    const chIdx = process.argv.indexOf('--channel');
    const channel = chIdx >= 0 ? process.argv[chIdx + 1] : null;
    regenerate(channel);
    break;
  }
  case '--write-dev':
    regenerate('development');
    break;
  case '--check': {
    if (snapshot() !== readFileSync(manifest, 'utf8')) {
      throw new Error('The generated catalog is stale. See i18n/README.md.');
    }
    const journal = process.argv.indexOf('--journal');
    if (journal >= 0 && !process.argv[journal + 1]) throw new Error('Missing journal checkout');
    checkPolicy(readFileSync(labels, 'utf8'), journal >= 0 && process.argv[journal + 1]);
    break;
  }
  default:
    throw new Error('Usage: node i18n/update.mjs --check | --write [--channel production|development] | --write-dev');
}
