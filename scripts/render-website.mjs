import { addReadingGuides } from './reading-guides.mjs';
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  buildAll,
  buildDaygroundPage,
  buildModule,
  buildVectors,
  importModule,
  OUT,
} from './gen-dayground.mjs';
import {
  finalizeWebsitePage,
  LOCALIZED_TEMPLATES,
  orderedLocales,
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  websiteHtmlLangFor,
  websiteLocaleSlug,
  websiteTemplate,
  websiteTextFor,
} from '../i18n/website.mjs';
import {
  installCommandLanguageActive,
  prefixInstallCommands,
} from './install-command-lang.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const pages = join(root, 'i18n/pages');
const LOCALIZED_BY_TEMPLATE = new Map(LOCALIZED_TEMPLATES.map((entry) => [entry.template, entry]));

function* templates(directory) {
  for (const entry of readdirSync(join(pages, directory), { withFileTypes: true })) {
    const path = join(directory, entry.name);
    if (entry.isDirectory()) yield* templates(path);
    else yield path;
  }
}

function renderTemplate(relPath, {
  locale,
  explicit,
  packaged,
  textFor,
  commandLanguageActive = installCommandLanguageActive,
}) {
  const message = (id, values) => textFor(locale, id, values);
  let rendered = websiteTemplate(readFileSync(join(pages, relPath), 'utf8'), message, locale);
  const entry = LOCALIZED_BY_TEMPLATE.get(relPath);
  if (entry) {
    rendered = finalizeWebsitePage(rendered, {
      route: entry.route,
      locale,
      explicit,
      indexable: entry.indexable,
      pickerPlacement: entry.pickerPlacement ?? 'footer',
      packaged,
      message,
    });
  }
  if (relPath === 'install.html' && commandLanguageActive) {
    rendered = prefixInstallCommands(rendered, locale);
  }
  return rendered;
}

export function renderWebsiteFile(relPath, options) {
  return renderTemplate(relPath, options);
}

function appendLocaleHeaders(baseHeaders, packaged) {
  const blocks = orderedLocales(packaged).map((loc) => (
    `/${websiteLocaleSlug(loc)}/*\n  Content-Language: ${websiteHtmlLangFor(loc)}`
  ));
  return `${baseHeaders.trimEnd()}\n\n${blocks.join('\n\n')}\n`;
}

export async function buildDist({
  outDir = 'dist/public',
  packaged = PACKAGED_LOCALES,
  textFor = websiteTextFor,
  commandLanguageActive = installCommandLanguageActive,
} = {}) {
  const targetDir = resolve(root, outDir);
  rmSync(targetDir, { recursive: true, force: true });
  cpSync(join(root, 'public'), targetDir, { recursive: true });

  addReadingGuides(targetDir);
  const mod = await importModule(buildModule());
  const vec = buildVectors(mod);

  const writeTarget = (relPath, body) => {
    const dest = join(targetDir, relPath);
    mkdirSync(dirname(dest), { recursive: true });
    writeFileSync(dest, body);
  };

  // Ensure bare localized pages match the supplied packaged set (and remain finalized).
  for (const entry of LOCALIZED_TEMPLATES) {
    const html = entry.isDayground
      ? buildDaygroundPage({ locale: SOURCE_LOCALE, explicit: false, packaged, textFor, vec })
      : renderTemplate(entry.template, {
        locale: SOURCE_LOCALE, explicit: false, packaged, textFor, commandLanguageActive,
      });
    writeTarget(entry.template, html);
  }

  // Emit pre-rendered /<slug>/... trees for every packaged locale (including /en/).
  for (const locale of orderedLocales(packaged)) {
    const slug = websiteLocaleSlug(locale);
    for (const entry of LOCALIZED_TEMPLATES) {
      const html = entry.isDayground
        ? buildDaygroundPage({ locale, explicit: true, packaged, textFor, vec })
        : renderTemplate(entry.template, {
          locale, explicit: true, packaged, textFor, commandLanguageActive,
        });
      writeTarget(join(slug, entry.template), html);
    }
  }

  const baseHeaders = readFileSync(join(root, 'public/_headers'), 'utf8');
  writeTarget('_headers', appendLocaleHeaders(baseHeaders, packaged));

  return targetDir;
}

const isMain = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const check = process.argv.includes('--check');
  const outIdx = process.argv.indexOf('--out');
  const outRoot = outIdx >= 0 && process.argv[outIdx + 1] ? resolve(root, process.argv[outIdx + 1]) : null;
  const distIdx = process.argv.indexOf('--dist');
  const distDir = distIdx >= 0 && process.argv[distIdx + 1] ? process.argv[distIdx + 1] : null;

  if (outRoot && check) throw new Error('Cannot combine --out with --check');
  if (distDir && (check || outRoot)) throw new Error('Cannot combine --dist with --check or --out');

  if (distDir) {
    const built = await buildDist({ outDir: distDir });
    console.log(`Built dist site at ${built} (${PACKAGED_LOCALES.length} locale(s)).`);
  } else {
    if (outRoot) {
      rmSync(outRoot, { recursive: true, force: true });
      cpSync(join(root, 'public'), join(outRoot, 'public'), { recursive: true });
    }

    const stale = [];
    function emit(path, output) {
      const target = join(outRoot || root, path);
      let current;
      try {
        current = readFileSync(target, 'utf8');
      } catch (error) {
        if (error.code !== 'ENOENT') throw error;
      }
      if (current === output) return;
      stale.push(path);
      if (check) return;
      mkdirSync(dirname(target), { recursive: true });
      writeFileSync(target, output);
    }

    for (const path of templates('')) {
      if (join('public', path) === OUT.page) continue;
      emit(join('public', path), renderTemplate(path, {
        locale: SOURCE_LOCALE,
        explicit: false,
        packaged: PACKAGED_LOCALES,
        textFor: websiteTextFor,
      }));
    }
    for (const [path, output] of Object.entries(await buildAll())) {
      emit(path, output);
    }

    if (check && stale.length) {
      throw new Error(`Stale website output: ${stale.join(', ')}. Run make render.`);
    }
    console.log(check ? 'Website output is current.' : `Rendered ${stale.length} changed website files.`);
  }
}
