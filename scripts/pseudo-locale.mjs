#!/usr/bin/env node
// Offline en-XA pseudo-locale sweep for both solstone.app and services.solstone.app.
// Transforms en-US catalog text nodes into bracketed, vowel-expanded ⟦...⟧ before
// placeholder interpolation, leaving i18n/generated/ and account/src/ untouched.
//
// Usage:
//   node scripts/pseudo-locale.mjs --strict
//   node scripts/pseudo-locale.mjs --strict --surface website|account|all
//   node scripts/pseudo-locale.mjs --strict --skip-browser
//   node scripts/pseudo-locale.mjs --strict --screenshots /var/tmp/out-pngs
//   node scripts/pseudo-locale.mjs --json
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { extname, join, normalize, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { runWebsitePseudoLocale } from './pseudo-locale/website.mjs';
import { runAccountPseudoLocale } from './pseudo-locale/account.mjs';

const repoRoot = resolve(fileURLToPath(new URL('../', import.meta.url)));

const args = process.argv.slice(2);
const strict = args.includes('--strict');
const skipBrowser = args.includes('--skip-browser');
const asJson = args.includes('--json');
const surfaceIdx = args.indexOf('--surface');
const surface = surfaceIdx >= 0 && args[surfaceIdx + 1] ? args[surfaceIdx + 1] : 'all';
const shotsIdx = args.indexOf('--screenshots');
const keepShotsDir = shotsIdx >= 0 && args[shotsIdx + 1] ? resolve(args[shotsIdx + 1]) : null;

if (!['all', 'website', 'account'].includes(surface)) {
  throw new Error(`Invalid --surface value: ${surface}`);
}

const MIME = {
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.woff2': 'font/woff2',
  '.json': 'application/json; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
};

const BROWSER_PAGES = [
  ['site-home', 'site:/'],
  ['site-install', 'site:/install'],
  ['site-download', 'site:/download'],
  ['site-download-android', 'site:/download/android'],
  ['site-features', 'site:/features'],
  ['site-gallery', 'site:/gallery'],
  ['site-join', 'site:/join'],
  ['site-releases', 'site:/releases'],
  ['site-brand', 'site:/brand'],
  ['site-404', 'site:/404'],
  ['acc-landing', 'account:/'],
  ['acc-catalog', 'account:/catalog-signedin'],
  ['acc-private-network', 'account:/private-network'],
  ['acc-backup', 'account:/services/backup'],
  ['acc-backup-erase', 'account:/services/backup/erase'],
  ['acc-spp', 'account:/confidential-processing'],
  ['acc-sme', 'account:/solstone-me'],
  ['acc-enable-spp', 'account:/enable/spp'],
  ['acc-enable-sme', 'account:/enable/solstone-me'],
  ['acc-transparency', 'account:/transparency'],
  ['acc-delete-review', 'account:/account/delete/review'],
  ['acc-support', 'account:/support'],
  ['acc-billing', 'account:/billing'],
  ['acc-emails', 'account:/sign-in/emails'],
  ['acc-terms', 'account:/terms'],
];

async function runBrowserPass(pagesMap, outDir) {
  const selected = BROWSER_PAGES
    .filter(([, key]) => pagesMap.has(key))
    .map(([slug, key]) => {
      const isAccount = key.startsWith('account:');
      return {
        slug,
        key,
        path: isAccount ? `/__acc_page/${slug}` : `/__site_page/${slug}`,
        widths: [390, 1280],
      };
    });
  if (!selected.length) throw new Error('No pages selected for browser pass');

  const manifestDir = mkdtempSync(join(tmpdir(), 'solstone-pseudo-manifest-'));
  const manifestPath = join(manifestDir, 'pages.json');
  writeFileSync(manifestPath, JSON.stringify(selected, null, 2));

  const portalCss = readFileSync(join(repoRoot, 'account/src/portal.css'));
  const { SUNARC_JS } = await import(pathToFileURL(join(repoRoot, 'account/src/sunarc.js')).href);
  const markSvg = readFileSync(join(repoRoot, 'public/static/mark.svg'));
  const faviconIco = readFileSync(join(repoRoot, 'public/favicon.ico'));
  const appleTouchPath = join(repoRoot, 'public/apple-touch-icon.png');
  const appleTouchPng = existsSync(appleTouchPath) ? readFileSync(appleTouchPath) : null;

  const server = createServer((req, res) => {
    const pathname = (req.url || '/').split('?')[0];
    const hit = selected.find((p) => p.path === pathname);
    if (hit) {
      let body = pagesMap.get(hit.key);
      if (hit.key.startsWith('account:')) {
        body = body
          .replace(/\/portal\.css(?:\?[^"']*)?/g, '/__acc_asset/portal.css')
          .replace(/\/sunarc\.js(?:\?[^"']*)?/g, '/__acc_asset/sunarc.js');
      }
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(body);
      return;
    }
    if (pathname === '/__acc_asset/portal.css') {
      res.writeHead(200, { 'Content-Type': 'text/css; charset=utf-8' });
      res.end(portalCss);
      return;
    }
    if (pathname === '/__acc_asset/sunarc.js') {
      res.writeHead(200, { 'Content-Type': 'text/javascript; charset=utf-8' });
      res.end(SUNARC_JS);
      return;
    }
    if (pathname === '/mark.svg') {
      res.writeHead(200, { 'Content-Type': 'image/svg+xml' });
      res.end(markSvg);
      return;
    }
    if (pathname === '/favicon.ico') {
      res.writeHead(200, { 'Content-Type': 'image/x-icon' });
      res.end(faviconIco);
      return;
    }
    if (pathname === '/apple-touch-icon.png') {
      if (appleTouchPng) {
        res.writeHead(200, { 'Content-Type': 'image/png' });
        res.end(appleTouchPng);
      } else {
        res.writeHead(204).end();
      }
      return;
    }
    if (pathname === '/site.webmanifest') {
      res.writeHead(200, { 'Content-Type': 'application/manifest+json' });
      res.end('{}');
      return;
    }
    if (pathname === '/passkey/auth/start') {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end('{}');
      return;
    }
    if (pathname.startsWith('/fonts/')) {
      const name = normalize(pathname.slice('/fonts/'.length));
      if (name.includes('..')) { res.writeHead(403).end(); return; }
      const full = join(repoRoot, 'account/src/fonts', name);
      if (existsSync(full)) {
        res.writeHead(200, { 'Content-Type': MIME[extname(full)] || 'application/octet-stream' });
        res.end(readFileSync(full));
        return;
      }
    }
    if (pathname.startsWith('/static/') || pathname.startsWith('/gallery/') || pathname.startsWith('/brand/')) {
      const rel = normalize(pathname.slice(1));
      if (rel.includes('..')) { res.writeHead(403).end(); return; }
      const full = join(repoRoot, 'public', rel);
      if (existsSync(full)) {
        res.writeHead(200, { 'Content-Type': MIME[extname(full)] || 'application/octet-stream' });
        res.end(readFileSync(full));
        return;
      }
    }
    res.writeHead(404).end('not found');
  });

  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;
  try {
    const { stdout, stderr, code } = await new Promise((resolveDone, rejectDone) => {
      const child = spawn(
        'uv',
        ['run', '--with', 'playwright', 'python3', join(repoRoot, 'scripts/pseudo-locale/browser.py'),
          '--base-url', baseUrl, '--manifest', manifestPath, '--out-dir', outDir],
        { stdio: ['ignore', 'pipe', 'pipe'] },
      );
      let out = '';
      let err = '';
      child.stdout.on('data', (d) => { out += d; });
      child.stderr.on('data', (d) => { err += d; });
      child.on('error', rejectDone);
      child.on('close', (exitCode) => resolveDone({ stdout: out, stderr: err, code: exitCode }));
    });
    if (stdout.trim().startsWith('{')) {
      const parsed = JSON.parse(stdout);
      return code === 0 ? parsed : { ...parsed, failed: true, stderr };
    }
    if (code !== 0) {
      throw new Error(`Browser pass failed: ${stderr || `exit ${code}`}`);
    }
    throw new Error(`Browser pass returned unexpected output: ${stdout.slice(0, 200)}`);
  } finally {
    server.close();
    rmSync(manifestDir, { recursive: true, force: true });
  }
}

const report = {
  surface,
  strict,
  website: null,
  account: null,
  browser: null,
};

const allPages = new Map();
let totalFindings = 0;

if (surface === 'all' || surface === 'website') {
  // Run in isolated child process when running both so module.registerHooks doesn't cross-contaminate?
  // Each file URL is distinct, so running sequentially in one process is clean and safe.
  const web = await runWebsitePseudoLocale(repoRoot);
  report.website = {
    stats: web.stats,
    nonLocalizedStatus: web.nonLocalizedStatus,
    findingCount: web.findings.length,
    findings: web.findings,
  };
  for (const [k, v] of web.pages) allPages.set(k, v);
  totalFindings += web.findings.length;
}

if (surface === 'all' || surface === 'account') {
  // Strict text pass wraps risk=legal/statutory text nodes in invisible markers so no
  // global allowlist hides hardcoded UI words; browser PNG pass renders them unmarked.
  const acc = await runAccountPseudoLocale(repoRoot, { markLegal: true });
  report.account = {
    stats: acc.stats,
    findingCount: acc.findings.length,
    findings: acc.findings,
  };
  totalFindings += acc.findings.length;
  if (!skipBrowser) {
    // Re-import account catalog cleanly via a fresh child only if needed; here replace
    // invisible markers directly before rendering into Chromium so legal text is pure English.
    for (const [k, v] of acc.pages) allPages.set(k, v.replace(/[\u2063\u2064]/g, ''));
  } else {
    for (const [k, v] of acc.pages) allPages.set(k, v);
  }
}

let browserFailed = false;
if (!skipBrowser) {
  const outDir = keepShotsDir || mkdtempSync(join(tmpdir(), 'solstone-pseudo-pngs-'));
  mkdirSync(outDir, { recursive: true });
  try {
    const br = await runBrowserPass(allPages, outDir);
    report.browser = {
      captured: br.captured,
      errors: br.errors || [],
      outDir: keepShotsDir ? outDir : '(temp cleaned)',
    };
    if (br.failed || (br.errors && br.errors.length)) browserFailed = true;
  } finally {
    if (!keepShotsDir) rmSync(outDir, { recursive: true, force: true });
  }
}

if (asJson) {
  console.log(JSON.stringify(report, null, 2));
} else {
  if (report.website) {
    console.log(`website: ${report.website.stats.transformed} transformed / ${report.website.stats.total} msgs, `
      + `${report.website.stats.staticTemplates} static templates, ${report.website.stats.releaseStreams} release streams, `
      + `${report.website.stats.dynamicDownloads} dynamic downloads, ${report.website.stats.permalink503Routes} 503 routes, `
      + `${report.website.findingCount} finding(s)`);
    for (const f of report.website.findings.slice(0, 60)) {
      console.log(`  [${f.kind}] ${f.route} (${f.surface}): ${f.tokens ? f.tokens.join(', ') : f.sample}`);
    }
    if (report.website.findings.length > 60) {
      console.log(`  ... +${report.website.findings.length - 60} more`);
    }
  }
  if (report.account) {
    console.log(`account: ${report.account.stats.transformed} transformed / ${report.account.stats.total} msgs `
      + `(legal=${report.account.stats.keptEnglishLegal}, statutory=${report.account.stats.keptEnglishStatutory}), `
      + `${report.account.stats.scenarios} scenarios, ${report.account.stats.emails} emails, `
      + `${report.account.findingCount} finding(s)`);
    for (const f of report.account.findings.slice(0, 60)) {
      console.log(`  [${f.kind}] ${f.route} (${f.surface}): ${f.tokens ? f.tokens.join(', ') : f.sample}`);
    }
    if (report.account.findings.length > 60) {
      console.log(`  ... +${report.account.findings.length - 60} more`);
    }
  }
  if (report.browser) {
    console.log(`browser: ${report.browser.captured} PNG capture(s) (${report.browser.outDir}), ${report.browser.errors.length} error(s)`);
    for (const e of report.browser.errors.slice(0, 30)) {
      console.log(`  [browser] ${e}`);
    }
  }
}

if (strict && (totalFindings > 0 || browserFailed)) {
  process.exit(1);
}
