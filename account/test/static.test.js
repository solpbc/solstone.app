// @vitest-environment node
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { FONT_FILES, PORTAL_CSS } from '../src/assets.js';
import { renderSupportDetail } from '../src/support-html.js';

const srcDir = join(dirname(fileURLToPath(import.meta.url)), '..', 'src');
const sourceFiles = listJsFiles(srcDir)
  .sort();
const sourceEntries = sourceFiles.map((name) => ({
  name,
  text: readFileSync(join(srcDir, name), 'utf8'),
}));
const source = sourceEntries.map((entry) => entry.text).join('\n');
const portalCss = readFileSync(join(srcDir, 'portal.css'), 'utf8');

describe('static source checks', () => {
  it('scans every src/*.js file', () => {
    expect(sourceFiles).toEqual([
      'admin.js',
      'assets.js',
      'billing-page.js',
      'billing.js',
      'cancel-contract.js',
      'credential-change.js',
      'crypto.js',
      'db.js',
      'deletion-contract.js',
      'deletion-coordinator.js',
      'deletion-hold.js',
      'deletion-origin.js',
      'deletion-readiness.js',
      'deletion-services.js',
      'deletion.js',
      'devices.js',
      'dispatch-tokens.js',
      'email.js',
      'emails.js',
      'enable-constants.js',
      'enable-proof.js',
      'enable.js',
      'guest-checkout.js',
      'html.js',
      'hub.js',
      'index.js',
      'inline/backup-erase.js',
      'inline/backup-reclaim.js',
      'inline/code-request.js',
      'inline/passkey-enroll.js',
      'inline/passkey-landing.js',
      'inline/support-draft.js',
      'inline/support-forms.js',
      'lost-passkey-page.js',
      'mcp-bridge.js',
      'night-layer.js',
      'night-sky.js',
      'owner-data-inventory.js',
      'owner-export-compose.js',
      'owner-export-local.js',
      'owner-export-path.js',
      'owner-export-relay.js',
      'owner-export-retained.js',
      'owner-export-support.js',
      'owner-export.js',
      'passkey-removal.js',
      'passkey.js',
      'pds-handles.js',
      'pds-policy.js',
      'pds-proof.js',
      'push.js',
      'r2-credential.js',
      'reach.js',
      'relay-grant.js',
      'renewal-notices.js',
      'renewed-year.js',
      'retention.js',
      'rules-words.js',
      's3.js',
      'service-access.js',
      'service-checkout.js',
      'session.js',
      'settings.js',
      'sme-billing.js',
      'sme-entitlement.js',
      'sme-service.js',
      'solstone-me-dns-sweep.js',
      'solstone-me-dns.js',
      'spb-billing.js',
      'spb-broker.js',
      'spb-closure.js',
      'spb-entitlement.js',
      'spb-erase-page.js',
      'spb-erasure.js',
      'spb-reclaim-page.js',
      'spb-recovery-proof.js',
      'spb-restore-grant.js',
      'spb-rotate.js',
      'spb-sweep.js',
      'spb-verifier.js',
      'spl-reach-issuer.js',
      'spp-allowance.js',
      'spp-authorize.js',
      'spp-billing.js',
      'spp-entitlement.js',
      'spp-service.js',
      'stripe-customers.js',
      'stripe.js',
      'subscription-created.js',
      'subscription-rules.js',
      'sunarc.js',
      'support-about.js',
      'support-constants.js',
      'support-html.js',
      'support-wire.js',
      'support.js',
      'withdrawal-rules.js',
      'withdrawal.js',
    ]);
  });

  it('only imports @simplewebauthn/server from passkey.js', () => {
    expect(sourceEntries
      .filter((entry) => entry.text.includes('@simplewebauthn/server'))
      .map((entry) => entry.name)).toEqual(['passkey.js']);
  });

  it('does not import @simplewebauthn/browser', () => {
    expect(source).not.toContain('@simplewebauthn/browser');
  });

  it('limits jose to the modules that issue or verify tokens', () => {
    expect(sourceEntries
      .filter((entry) => entry.text.includes('jose'))
      .map((entry) => entry.name)).toEqual(['admin.js', 'mcp-bridge.js', 'r2-credential.js', 'spb-restore-grant.js']);
  });

  it('does not import from scouts', () => {
    expect(source).not.toMatch(/\.\.\/scouts|scouts\//);
  });

  it('does not use debug logging or log PII-shaped values', () => {
    expect(source).not.toContain(['console', 'log'].join('.'));
    // Canonical PII enforcement lives in runtime console-spy assertions for retention, kill switches, and admin.
  });

  it('targets the real support service binding', () => {
    const toml = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'wrangler.toml'), 'utf8');

    expect(toml).toContain('service = "extro-support"');
    expect(toml).not.toContain(['support', 'worker'].join('-'));
  });

  it('configures SPL_REACH_ISSUE_LIMIT (4/60s) and retires SPL sales while keeping the enrollment pause operator-controlled', () => {
    const toml = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'wrangler.toml'), 'utf8');
    expect(toml).toMatch(/name = "SPL_REACH_ISSUE_LIMIT"[\s\S]*?simple = \{ limit = 4, period = 60 \}/);
    const varsSection = toml.split(/^\[vars\]\s*$/m)[1].split(/^\[/m)[0];
    expect(varsSection).toMatch(/^SPL_SALES_RETIRED = "true"$/m);
    expect(varsSection).not.toMatch(/^\s*SPL_NEW_HOMES_PAUSED\s*=/m);
  });

  it('refuses the subscription rules on while any of their placeholder wording remains', () => {
    const toml = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'wrangler.toml'), 'utf8');
    if (!/^SUBSCRIPTION_RULES = "on"$/m.test(toml)) return;
    const marked = sourceEntries
      .filter((entry) => entry.name !== 'subscription-rules.js')
      .filter((entry) => entry.text.includes('placeholder(') || entry.text.includes('PLACEHOLDER pending the approved subscription-rules wording'))
      .map((entry) => entry.name);
    expect(marked).toEqual([]);
  });

  it('keeps logging to the audit stream only: logpush on, observability and tail consumers off', () => {
    const toml = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'wrangler.toml'), 'utf8');

    expect(toml).toMatch(/^logpush = true$/m);
    expect(toml).toMatch(/^\[observability\]\nenabled = false$/m);
    expect(toml).not.toMatch(/^\s*(?:logpush\s*=\s*false|tail_consumers|\[\[tail_consumers\]\]|\[observability\.)/m);
  });

  it('keeps embedded portal css in sync with the source file', () => {
    expect(portalCss).toBe(PORTAL_CSS);
  });

  it('keeps every acknowledgement checkbox on the shared accessible control contract', () => {
    const srcText = `${source}\n${portalCss}`;
    const checkboxInputs = srcText.match(/<input\b[^>]*type="checkbox"[^>]*>/g) || [];
    const ackLabels = srcText.match(/<label class="ack"(?: lang="(?:en|\$\{checkoutLang\(\)\})")?>[\s\S]*?<\/label>/g) || [];
    const ackInputs = ackLabels.flatMap((label) => label.match(/<input\b[^>]*type="checkbox"[^>]*>/g) || []);

    expect(checkboxInputs.length).toBeGreaterThan(0);
    for (const input of checkboxInputs) {
      expect(input).toMatch(/name="(?:data_ack|confirmation|start_now)" value="(?:yes|remove_details)" required/);
      expect(input).not.toMatch(/\bstyle\s*=/);
    }
    expect(ackInputs).toEqual(checkboxInputs);
    expect(srcText).not.toContain('width:auto;min-height:0;margin:0');

    const ackRule = portalCss.match(/(?:^|\n)\.ack\s*\{([^}]*)\}/)?.[1] || '';
    const checkboxRule = portalCss.match(/(?:^|\n)\.ack input\[type=checkbox\]\s*\{([^}]*)\}/)?.[1] || '';
    const focusRule = portalCss.match(/(?:^|\n)\.ack input\[type=checkbox\]:focus-visible\s*\{([^}]*)\}/)?.[1] || '';
    const px = (rule, property) => Number(rule.match(new RegExp(`${property}:\\s*(\\d+(?:\\.\\d+)?)px`))?.[1]);

    expect(px(ackRule, 'min-height')).toBeGreaterThanOrEqual(46);
    expect(px(checkboxRule, 'width')).toBeGreaterThanOrEqual(20);
    expect(px(checkboxRule, 'height')).toBeGreaterThanOrEqual(20);
    expect(checkboxRule).toContain('flex: none');
    expect(checkboxRule).toContain('accent-color: var(--orange)');
    expect(focusRule).toContain('outline: 2px solid var(--focus)');
  });

  it('describes the close boundary without claiming every support record disappears', () => {
    const page = renderSupportDetail({
      request: { id: 'synthetic', subject: 'example', status: 'open' },
      forms: { reply: { operationKey: 'reply' }, close: { operationKey: 'close' } },
    });
    expect(page).toContain('the support service permanently removes submitted request details');
    expect(page).toContain('working classification');
    expect(page).toContain('limited delivery and retry records remain');
    expect(page).not.toContain('support-side metadata');
    expect(page).toContain('closing removes that summary with the rest of the request details');
    expect(page).toContain('the narrow ownership and closure records needed to show it to me');
  });

  it('keeps embedded font blobs in sync with source files', () => {
    const diskFonts = readdirSync(join(srcDir, 'fonts')).filter((n) => n.endsWith('.woff2')).sort();
    const embeddedFonts = Object.keys(FONT_FILES).sort();
    expect(embeddedFonts).toEqual(diskFonts);
    for (const name of diskFonts) {
      expect(Buffer.from(FONT_FILES[name], 'base64')).toEqual(readFileSync(join(srcDir, 'fonts', name)));
    }
  });
});

function listJsFiles(dir, root = dir) {
  const files = [];
  for (const name of readdirSync(dir, { withFileTypes: true })) {
    const fullPath = join(dir, name.name);
    if (name.isDirectory()) {
      files.push(...listJsFiles(fullPath, root));
    } else if (name.name.endsWith('.js')) {
      files.push(relative(root, fullPath).replace(/\\/g, '/'));
    }
  }
  return files;
}

function stripColourComments(text) {
  const withoutBlocks = text.replace(/\/\*[\s\S]*?\*\//g, '');
  return withoutBlocks.replace(/(^|[^:])\/\/[^\n]*/g, '$1');
}

function exemptRootCustomProps(text) {
  let out = '';
  let i = 0;
  while (i < text.length) {
    const idx = text.indexOf(':root', i);
    if (idx < 0) {
      out += text.slice(i);
      break;
    }
    const before = idx > 0 ? text[idx - 1] : '';
    if (/[\w-]/.test(before)) {
      out += text.slice(i, idx + 5);
      i = idx + 5;
      continue;
    }
    const open = text.indexOf('{', idx);
    if (open < 0 || text.slice(idx + 5, open).trim() !== '') {
      out += text.slice(i, idx + 5);
      i = idx + 5;
      continue;
    }
    let depth = 0;
    let j = open;
    for (; j < text.length; j += 1) {
      if (text[j] === '{') depth += 1;
      else if (text[j] === '}') {
        depth -= 1;
        if (depth === 0) {
          j += 1;
          break;
        }
      }
    }
    const block = text.slice(open, j);
    const stripped = block.replace(/(^|[{;}])(\s*)--[\w-]+\s*:[^;]*/g, '$1$2');
    out += text.slice(i, open) + stripped;
    i = j;
  }
  return out;
}

function allowMarkSvg(text) {
  return text.replace(/const MARK_SVG = '[\s\S]*?';/, (literal) => literal
    .replace('fill="#FFCC33"', 'fill=""')
    .replace('stroke="#E8913A"', 'stroke=""'));
}

function colourLiterals(text) {
  const prepared = allowMarkSvg(exemptRootCustomProps(stripColourComments(text)));
  const hits = [];
  const patterns = [
    /(?<![A-Za-z0-9])#(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{4}|[0-9a-fA-F]{3})(?![0-9a-fA-F])/g,
    /(?:rgba?|hsla?)\(\s*[0-9.]/gi,
    /(?<![\w-])(?:white|black)(?![\w-])/gi,
  ];
  for (const pattern of patterns) {
    for (const match of prepared.matchAll(pattern)) hits.push(match[0]);
  }
  return hits;
}

describe('portal colour literals', () => {
  const colourFiles = [
    join(srcDir, 'portal.css'),
    join(srcDir, 'assets.js'),
    join(srcDir, 'html.js'),
    join(srcDir, 'support-html.js'),
    ...readdirSync(join(srcDir, 'inline'))
      .filter((name) => name.endsWith('.js'))
      .map((name) => join(srcDir, 'inline', name)),
  ];

  it('finds none in the portal content files', () => {
    const hits = colourFiles.flatMap((file) => colourLiterals(readFileSync(file, 'utf8')).map((hit) => `${relative(srcDir, file)}: ${hit}`));
    expect(hits).toEqual([]);
  });

  it('flags literals in strings and passes the exemptions', () => {
    expect(colourLiterals('const s = "color:#A15F17";')).not.toEqual([]);
    expect(colourLiterals('const svg = \'<svg stroke="#B06A1A"></svg>\';')).not.toEqual([]);
    expect(colourLiterals(':root { --x: #A15F17; }')).toEqual([]);
    expect(colourLiterals(':root { --a: #111111; --b: rgb(1, 2, 3); }')).toEqual([]);
    expect(colourLiterals('white-space:nowrap')).toEqual([]);
    expect(colourLiterals('white-space:pre-wrap')).toEqual([]);
    expect(colourLiterals('see https://example.com for docs')).toEqual([]);
    expect(colourLiterals('style="--x:#A15F17;color:var(--x)"')).not.toEqual([]);
  });
});

describe('per-request i18n discipline', () => {
  const I18N_CALL_RE = /\b(t|tPlain|htmlText|attrText|scriptText|countText|termsText|htmlLang|accountLocale)\s*\(/;

  it('has no unpinned module-load i18n calls in account/src', () => {
    const violations = [];
    const scan = (dir) => {
      for (const entry of readdirSync(dir, { withFileTypes: true })) {
        const full = join(dir, entry.name);
        if (entry.isDirectory()) { scan(full); continue; }
        if (!entry.name.endsWith('.js')) continue;
        const src = readFileSync(full, 'utf8');
        if (!src.includes('i18n/account.mjs')) continue;
        // Contract-path modules that locally alias t -> english(() => rawT(...)) are pinned.
        if (/^const t = \([^)]*\) => english\(\(\) => rawT\(/m.test(src)) continue;
        let topKind = 'none';
        let topHeader = '';
        const lines = src.split('\n');
        for (let i = 0; i < lines.length; i++) {
          const line = lines[i];
          if (/^(export\s+)?(async\s+)?function\b/.test(line)) { topKind = 'fn'; continue; }
          if (/^(export\s+)?class\b/.test(line)) { topKind = 'class'; continue; }
          if (/^(export\s+)?const\s+[A-Za-z0-9_]+\s*=\s*(\([^)]*\)|[A-Za-z0-9_]+)\s*=>/.test(line)) { topKind = 'arrow'; continue; }
          if (/^(export\s+)?(const|let)\s+[A-Za-z0-9_]+\s*=/.test(line)) {
            topKind = 'decl';
            topHeader = line;
          }
          if (topKind !== 'decl') continue;
          const trimmed = line.trim();
          if (trimmed.startsWith('//') || trimmed.startsWith('import ')) continue;
          if (I18N_CALL_RE.test(line) && !line.includes('english(') && !topHeader.includes('english(') && !/\benT\(/.test(line)) {
            violations.push(`${relative(srcDir, full)}:${i + 1}: ${trimmed}`);
          }
        }
      }
    };
    scan(srcDir);
    expect(violations).toEqual([]);
  });
});
