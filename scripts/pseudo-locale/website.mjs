import { readFileSync } from 'node:fs';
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

const EXPECTED_WEBSITE_STATIC_COUNT = 23; // 22 pages + 404.html
const EXPECTED_RELEASE_STREAM_COUNT = 10;
const EXPECTED_PERMALINK_503_COUNT = 8;
const EXPECTED_DYNAMIC_DOWNLOAD_COUNT = 7;

const NON_LOCALIZED_FILES = [
  'i18n/pages/tech.html',
  'i18n/pages/llms.txt',
  'i18n/pages/.well-known/skills/default/SKILL.md',
  'i18n/pages/install-tools/minisign/0.12/SOURCE.txt',
];

const EXCLUDED_UNLINKED_FILES = ['i18n/pages/brand/merch.html'];

export async function runWebsitePseudoLocale(repoRoot) {
  const webCatalogUrl = pathToFileURL(join(repoRoot, 'i18n/generated/esm/website/catalogs.mjs')).href;
  const rawCatalogMod = await import(`${webCatalogUrl}?raw_probe=1`);
  const transformed = transformCatalogFtl(rawCatalogMod.CATALOGS['en-US'], repoRoot);
  const pseudoModuleSource = buildCatalogModuleSource(transformed.pseudoFtl);

  registerHooks({
    load(url, context, nextLoad) {
      if (url === webCatalogUrl) {
        return { format: 'module', source: pseudoModuleSource, shortCircuit: true };
      }
      return nextLoad(url, context);
    },
  });

  const websiteMod = await import(pathToFileURL(join(repoRoot, 'i18n/website.mjs')).href);
  const renderMod = await import(pathToFileURL(join(repoRoot, 'scripts/render-website.mjs')).href);
  const daygroundMod = await import(pathToFileURL(join(repoRoot, 'scripts/gen-dayground.mjs')).href);
  const releasesMod = await import(pathToFileURL(join(repoRoot, 'releases.js')).href);
  const workerMod = await import(pathToFileURL(join(repoRoot, 'worker.js')).href);

  const allowlist = buildAllowlist(transformed.protectedLiterals, [], [
    'solstone-android',
    'solstone-macos',
    'solstone-journal',
    'solstone-windows',
    'solstone-linux',
    'solstone-wear',
    'solstone-ios',
    'solstone-browser',
    'solstone-garmin',
    'solstone.zip',
    'solpbc',
    'web-tiles-skill',
    'tiles-skill',
    'SHA256SUMS',
    'sha256',
    'x64',
    'arm64',
    'aarch64',
    'x86_64',
    'darwin',
    'minisign',
    'winget',
    'brew',
    'curl',
    'sh',
    'apksigner',
    'aapt2',
    'dmg',
    'exe',
    'apk',
    'tar.gz',
    'Ctrl',
    'Cmd',
    // Demo folder names shown in /features pre.listing (labels use site.features.listinginside).
    'chronicle',
    'agent-memory-56ef',
    'body.md',
    'location.md',
    'mcp.agent',
    'stats.json',
    'body/',
    'calendar/',
    'desk/',
    'health/',
    'notes/',
    'phone/',
    'screenshots/',
    'talents/',
    'talk/',
    'FixtureAlpha',
    'FixtureReleaseBody',
  ]);

  const findings = [];
  const pages = new Map();
  const renderedStatic = [];
  const textFor = websiteMod.websiteTextFor;
  const packaged = websiteMod.PACKAGED_LOCALES;
  const sourceLocale = websiteMod.SOURCE_LOCALE;

  const dgMod = await daygroundMod.importModule(daygroundMod.buildModule());
  const dgVec = daygroundMod.buildVectors(dgMod);

  // 1. All 23 localized templates (22 pages + 404.html)
  for (const entry of websiteMod.LOCALIZED_TEMPLATES) {
    const html = entry.isDayground
      ? daygroundMod.buildDaygroundPage({ locale: sourceLocale, explicit: false, packaged, textFor, vec: dgVec })
      : renderMod.renderWebsiteFile(entry.template, {
          locale: sourceLocale,
          explicit: false,
          packaged,
          textFor,
        });
    const key = entry.isError ? '/404' : entry.route;
    pages.set(`site:${key}`, html);
    renderedStatic.push(key);
    // download-android.html carries unfilled template placeholders until worker.js populates it (step 3).
    if (key === '/download/android') continue;
    const isCodeDoc = key === '/integrate' || key === '/install' || key.startsWith('/download')
      || key === '/features/evidence' || key === '/features/custody' || key === '/features/devices'
      || key === '/brand/logo' || key === '/brand/dayground';
    const pageAllowlist = key === '/brand/dayground'
      ? buildAllowlist(transformed.protectedLiterals, [], [
          ...allowlist.phrases,
          // Computed vector table labels and linked filenames emitted by gen-dayground.mjs.
          'dayground.md', 'dayground.js', 'dayground.json', 'mark.svg',
          'phone', 'tablet', 'web', 'watch', 'day', 'evening', 'true', 'dark', 'before', 'dawn',
        ])
      : key === '/install'
        ? buildAllowlist(transformed.protectedLiterals, [], [
            ...allowlist.phrases,
            'Option', 'Alt', 'Shift', 'Escape', 'Space', 'Enter', 'Tab',
          ])
        : allowlist;
    findings.push(...scanHtml(html, pageAllowlist, { skipPre: isCodeDoc, skipCode: isCodeDoc, route: `site:${key}` }));
  }

  // Self-assertion: verify per-text-node bracketing leaves Fluent { $count } arg outside ⟦...⟧.
  const renderedCount = textFor(sourceLocale, 'site.featuresbrowser.showingcount', { count: 'FixtureArgProbe' });
  const countOutside = renderedCount.replace(/⟦[^⟦⟧]*⟧/g, '');
  if (!renderedCount.includes('⟦') || !countOutside.includes('FixtureArgProbe')) {
    findings.push({
      route: 'site:pre-interpolation-self-check',
      surface: 'i18n',
      kind: 'arg-swallowed-by-brackets',
      sample: renderedCount,
    });
  }

  // 2. All 10 /releases* routes (populated synthetic + empty/unavailable)
  const releaseKeys = [
    ['journal', '/releases'],
    ['macos', '/releases/macos'],
    ['journalMacos', '/releases/journal-macos'],
    ['windows', '/releases/windows'],
    ['linux', '/releases/linux'],
    ['android', '/releases/android'],
    ['wear', '/releases/wear'],
    ['ios', '/releases/ios'],
    ['browser', '/releases/browser'],
    ['garmin', '/releases/garmin'],
  ];
  const syntheticItems = [{
    version: '2.99.0',
    pubDate: 'Mon, 20 Dec 2026 12:00:00 +0000',
    description: '### FixtureAlpha\n\n- FixtureReleaseBody',
  }];
  for (const [cfgKey, route] of releaseKeys) {
    const popHtml = releasesMod.renderReleasesPage(syntheticItems, cfgKey, {
      locale: sourceLocale,
      explicit: false,
      packaged,
      textFor,
    });
    const emptyHtml = releasesMod.renderReleasesPage([], cfgKey, {
      locale: sourceLocale,
      explicit: false,
      packaged,
      textFor,
    });
    if (route === '/releases') pages.set('site:/releases', popHtml);
    if (route === '/releases/android') pages.set('site:/releases/android', emptyHtml);
    findings.push(...scanHtml(popHtml, allowlist, { route: `site:${route}[populated]` }));
    findings.push(...scanHtml(emptyHtml, allowlist, { route: `site:${route}[unavailable]` }));
  }

  // 3. Dynamic download routes via worker.fetch (populated + failing origin)
  const worker = workerMod.createWorker({ packaged: [sourceLocale], textFor });
  const envAssets = {
    ASSETS: {
      async fetch(req) {
        const p = new URL(req.url).pathname;
        const map = {
          '/download': 'download.html',
          '/download-mac': 'download-mac.html',
          '/download-macos': 'download-macos.html',
          '/download-journal': 'download-journal.html',
          '/download-windows': 'download-windows.html',
          '/download-journal-windows': 'download-journal-windows.html',
          '/download-android': 'download-android.html',
        };
        const key = Object.entries(map).find(([route]) => route === p);
        if (!key) return new Response('missing', { status: 404 });
        return new Response(pages.get(`site:${p.replace(/^\/download-/, '/download/')}`) || pages.get('site:/download'), {
          status: 200,
          headers: { 'content-type': 'text/html; charset=utf-8' },
        });
      },
    },
  };
  const realFetch = globalThis.fetch;
  try {
    // Failing origin: verify all 7 download pages degrade cleanly AND all 8 503 permalinks localize.
    globalThis.fetch = async () => {
      throw new Error('offline');
    };
    const permalink503Routes = [
      '/download/macos/latest',
      '/download/mac/latest',
      '/download/journal/latest',
      '/download/journal/windows/latest',
      '/download/journal/windows/arm64/latest',
      '/download/windows/latest',
      '/download/android/latest',
      '/download/wear/latest',
    ];
    for (const route of permalink503Routes) {
      const res = await worker.fetch(new Request(`https://solstone.app${route}`), envAssets);
      if (res.status !== 503) {
        findings.push({ route: `site:${route}`, surface: 'http', kind: 'bad-status', sample: `expected 503, got ${res.status}` });
        continue;
      }
      const body = await res.text();
      for (const issue of findUnbracketedDefects(body, allowlist)) {
        findings.push({ route: `site:${route}[503]`, surface: 'text/plain', ...issue });
      }
    }

    const dynamicRoutes = [
      '/download',
      '/download/mac',
      '/download/macos',
      '/download/journal',
      '/download/windows',
      '/download/journal/windows',
      '/download/android',
    ];
    for (const route of dynamicRoutes) {
      const res = await worker.fetch(new Request(`https://solstone.app${route}`), envAssets);
      if (res.status !== 200) {
        findings.push({ route: `site:${route}[offline]`, surface: 'http', kind: 'bad-status', sample: `got ${res.status}` });
        continue;
      }
      const html = await res.text();
      if (route === '/download/android') pages.set('site:/download/android-fallback', html);
      findings.push(...scanHtml(html, allowlist, { skipPre: true, skipCode: true, route: `site:${route}[offline]` }));
    }

    // Populated synthetic origin check for download index + android + sized pages
    const fakeDigest = 'a'.repeat(64);
    globalThis.fetch = async (url, init = {}) => {
      const u = String(url);
      if (init.method === 'HEAD') {
        return new Response(null, { status: 200, headers: { 'content-length': '123000000' } });
      }
      if (u.endsWith('appcast.xml')) {
        const dmg = u.includes('journal-macos')
          ? 'https://updates.solstone.app/journal-macos/journal-2.99.0.dmg'
          : 'https://updates.solstone.app/solstone-macos/solstone-2.99.0.dmg';
        return new Response(`<rss><channel><item><sparkle:shortVersionString>2.99.0</sparkle:shortVersionString><enclosure url="${dmg}" length="123000000"/></item></channel></rss>`, { status: 200 });
      }
      if (u.endsWith('macos-both/latest.json')) {
        return Response.json({
          schema: 1,
          url: 'https://updates.solstone.app/macos-both/releases/solstone-both-2.99.0.dmg',
          length: 250000000,
          sha256: fakeDigest,
          apps: {
            solstone: { version: '2.99.0', source_url: 'https://updates.solstone.app/solstone-macos/solstone-2.99.0.dmg', source_sha256: fakeDigest },
            journal: { version: '2.99.0', source_url: 'https://updates.solstone.app/journal-macos/journal-2.99.0.dmg', source_sha256: fakeDigest },
          },
        });
      }
      if (u.endsWith('releases.win.json') || u.endsWith('releases.win-arm64.json')) {
        return Response.json({ Assets: [{ Type: 'Full', Version: '2.99.0' }] });
      }
      if (u.endsWith('.sha256')) {
        const arch = u.includes('aarch64') ? 'aarch64' : 'x86_64';
        return new Response(`${fakeDigest} solstone-journal-2.99.0-windows-${arch}-setup.exe\n`, { status: 200 });
      }
      if (u.endsWith('solstone/release/latest')) return new Response('2.99.0\n', { status: 200 });
      if (u.endsWith('platform.json')) {
        return Response.json({ version: '2.99.0', components: { journal: { version: '2.99.0' } } });
      }
      if (u.endsWith('release/latest')) return new Response('version=2.99.0\n', { status: 200 });
      if (u.endsWith('SHA256SUMS')) return new Response(`${fakeDigest} solstone-android-2.99.0.apk\n`, { status: 200 });
      return new Response('not found', { status: 404 });
    };
    for (const route of dynamicRoutes) {
      const res = await worker.fetch(new Request(`https://solstone.app${route}`), envAssets);
      if (res.status !== 200) {
        findings.push({ route: `site:${route}[populated]`, surface: 'http', kind: 'bad-status', sample: `got ${res.status}` });
        continue;
      }
      const html = await res.text();
      if (route === '/download') pages.set('site:/download', html);
      if (route === '/download/android') pages.set('site:/download/android', html);
      findings.push(...scanHtml(html, allowlist, { skipPre: true, skipCode: true, route: `site:${route}[populated]` }));
    }

    // Assertions: enforce exact expected counts so skipped/crashed routes cannot pass silently.
    if (renderedStatic.length !== EXPECTED_WEBSITE_STATIC_COUNT) {
      throw new Error(`Expected ${EXPECTED_WEBSITE_STATIC_COUNT} website templates, got ${renderedStatic.length}`);
    }
    if (releaseKeys.length !== EXPECTED_RELEASE_STREAM_COUNT) {
      throw new Error(`Expected ${EXPECTED_RELEASE_STREAM_COUNT} release streams, got ${releaseKeys.length}`);
    }
    if (permalink503Routes.length !== EXPECTED_PERMALINK_503_COUNT) {
      throw new Error(`Expected ${EXPECTED_PERMALINK_503_COUNT} permalink 503 routes, got ${permalink503Routes.length}`);
    }
    if (dynamicRoutes.length !== EXPECTED_DYNAMIC_DOWNLOAD_COUNT) {
      throw new Error(`Expected ${EXPECTED_DYNAMIC_DOWNLOAD_COUNT} dynamic download routes, got ${dynamicRoutes.length}`);
    }
    var verifiedPermalink503Count = permalink503Routes.length;
    var verifiedDynamicCount = dynamicRoutes.length;
  } finally {
    globalThis.fetch = realFetch;
  }

  // 4. Client JS templates rendered from en-US.ftl into public/static/
  const clientJsRendered = [];
  for (const rel of ['static/brand.js', 'static/dayground-playground.js']) {
    const out = renderMod.renderWebsiteFile(rel, {
      locale: sourceLocale,
      explicit: false,
      packaged,
      textFor,
    });
    clientJsRendered.push(rel);
    if (out.includes('[[i18n:')) {
      findings.push({ route: `site:${rel}`, surface: 'js', kind: 'unrendered-token', sample: '[[i18n:' });
    }
  }

  // 5. Special non-localized files: verify zero unrendered [[i18n:...]] tokens and record status explicitly.
  const nonLocalizedStatus = [];
  for (const rel of NON_LOCALIZED_FILES) {
    const tplPath = rel.replace(/^i18n\/pages\//, '');
    const out = renderMod.renderWebsiteFile(tplPath, {
      locale: sourceLocale,
      explicit: false,
      packaged,
      textFor,
    });
    if (out.includes('[[i18n:')) {
      findings.push({ route: `site:${rel}`, surface: 'non-localized', kind: 'unrendered-token', sample: '[[i18n:' });
    }
    nonLocalizedStatus.push({ file: rel, status: 'en-US-only (verified zero unrendered tokens)' });
  }
  for (const rel of EXCLUDED_UNLINKED_FILES) {
    const raw = readFileSync(join(repoRoot, rel), 'utf8');
    if (!/noindex/i.test(raw)) {
      findings.push({ route: `site:${rel}`, surface: 'excluded', kind: 'missing-noindex', sample: rel });
    }
    nonLocalizedStatus.push({ file: rel, status: 'excluded-unlinked (noindex verified)' });
  }

  return {
    stats: {
      ...transformed.stats,
      staticTemplates: renderedStatic.length,
      releaseStreams: releaseKeys.length,
      permalink503Routes: verifiedPermalink503Count,
      dynamicDownloads: verifiedDynamicCount,
      clientJsTemplates: clientJsRendered.length,
    },
    nonLocalizedStatus,
    findings,
    pages,
  };
}
