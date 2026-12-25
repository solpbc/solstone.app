import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { websiteTextFor, SOURCE_LOCALE } from '../i18n/website.mjs';

// Published articles and exhibits are source artifacts. Add site navigation
// only to the distribution, keeping a byte-identical copy for download.
const historical = new Set([
  'your-agents-can-work-from-your-journal', 'v2-is-out', 'a-preview-of-v2',
  'eleven-releases-then-we-stopped', 'two-weeks-of-solstone',
  'sol-keeps-a-journal', 'your-journal-on-your-device',
]);

// A floating control would cover prose. Reserve the edge tab for viewers
// that own the viewport, where a header would displace the artwork.
const immersive = new Set([
  'apart-not-untied', 'people-constellation', 'the-theatre', '2025-wrapped',
  'my-2025-stitched', 'the-jar', 'atlas-where-i-spent-2025', 'year-in-photos',
  'living-cells', 'map-of-the-year', 'my-2025-encyclopedia', '2025-in-pixels',
]);

const styles = {
  'apart-not-untied/index.html': '#drawer[aria-hidden="true"]{display:none} .drawer{box-sizing:border-box;max-width:100vw}',
  'my-2025-encyclopedia/index.html': 'main a{text-decoration:underline} @media(max-width:640px){header.bar{flex-wrap:wrap;gap:8px;padding:8px 12px} .bar .search{order:5;flex:1 0 100%;max-width:100%}.bar .search input{box-sizing:border-box}.bar .mark{white-space:normal;flex:1}}',
  'every-moment-as-a-dot/index.html': '#person-sel{box-sizing:border-box;min-width:0;max-width:100%}',
  '2025-in-pixels/index.html': '#drawer[aria-hidden="true"],#insp[aria-hidden="true"]{visibility:hidden}',
  '2025-wrapped/claude/index.html': '.prog button{min-height:26px;min-width:24px} @media(max-width:540px){.top{flex-wrap:wrap;gap:2px 8px}.top .prog{flex-basis:100%;order:5;gap:2px;overflow-x:auto}}',
  '2025-wrapped/chatgpt.html': '#progress button{min-width:24px} @media(max-width:540px){#top{flex-wrap:wrap;gap:2px 8px}#progress{flex-basis:100%;order:5;gap:2px;overflow-x:auto}}',
  'year-in-photos/index.html': '#scrub{height:42px} #months{position:static;display:flex;height:auto;overflow-x:auto} #months button{position:static;transform:none;flex:1 0 28px;min-height:32px;font-size:11px;color:#cbc3b9} #months button.cur{color:white;text-decoration:underline}',
  'three-objects-from-a-year/index.html': '.eyebrow,.edition,nav button:not([aria-selected=true]),.focustoggle,.instructions{color:#60594e}',
  'the-week-that-stopped/index.html': 'td a{display:inline-block;min-height:24px}',
  'atlas-where-i-spent-2025/index.html': '#insp:not(.on){visibility:hidden} .pin{min-width:24px;min-height:24px}',
  'tuesday-before-light/index.html': '.margin .src,.ch-head .span,.ch-head .linger{opacity:1}',
  'idea-trails/index.html': ':root{--ink3:#60574f}',
  'sleep-and-energy/claude.html': ':root{--ink3:#b3ac9c}',
  'dear-data-postcards/chatgpt.html': '.eyebrow,.small,#foot{color:#615749}',
  'portrait-of-the-year/claude.html': '.wall a.matching{background:#ffdf84;color:#35271a} details.receipt>summary .rs-hint{color:#63594b}',
  'brief-me-for-tomorrow/claude.html': '.leaf,.who-head .mono{color:#805915}',
};

const escape = s => s.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;');

function repair(name, html, label) {
  switch (name) {
    case 'year-in-photos/index.html': {
      const months = html.match(/<div id="months">.*?<\/div>/)?.[0];
      if (!months) throw new Error('Missing month controls in ' + name);
      return html.replace(months, '').replace('<div class="row" style="position:relative">', months + '\n<div class="row" style="position:relative">');
    }
    case '2025-in-pixels/index.html':
      return html.replace('id="careBtn"', 'id="careBtn" aria-label="' + label('care') + '"')
        .replace('t.dataset.i=d.i;', 't.dataset.i=d.i;t.setAttribute("role","img");')
        .replace('id="hover" role="tooltip"', 'id="hover" aria-hidden="true"');
    case 'five-exact-tables/index.html':
      return html.replaceAll('<select id="flt">', '<select id="flt" aria-label="' + label('filterrows') + '">');
    case 'sleep-and-energy/chatgpt.html':
      return html.replace('<svg role="img"', '<svg role="group" aria-label="' + label('sleepchart') + '"');
    case 'sleep-and-energy/claude.html':
      return html.replace('<header class="hero wrap">', '<div class="hero wrap">').replace('</header>', '</div>')
        .replace('<aside class="drawer" id="care"', '<div class="drawer" id="care"')
        .replace(/(id="care"[^]*?)<\/aside>/, '$1</div>').replace('id="tip" role="tooltip"', 'id="tip" aria-hidden="true"');
    case 'year-as-an-object/chatgpt-legend.html':
      return html.replace('role="img"', 'role="group"').replaceAll('<th></th>', '<td></td>');
    case 'the-rest-is-arithmetic/index.html':
    case 'ready-for-the-appointment/index.html':
      return html.replace('role="img"', 'role="group"');
    case 'tuesday-before-light/index.html':
      return html.replace('--pencil:#66707C', '--pencil:#545e68');
    case 'atlas-where-i-spent-2025/index.html':
      // Preserve the diameter of the visible pin and its center on the map.
      return html.replace(/b\.style\.transform=`translate\(\$\{sx-24\}[^;]+;placed\.push\(\[sx-26,[^;]+?\]\)/, `
        // Keep photo controls clear of the map's pins and previously laid out photos.
        const offsets = [[0,-46],[-44,-42],[44,-42],[-50,0],[50,0],[0,46],[-44,42],[44,42]];
        const [dx,dy] = offsets.find(([x,y]) => {
          const box = [sx+x-25,sy+y-25,sx+x+25,sy+y+25];
          return box[0]>=0 && box[2]<=W && !placed.some(other => ov(box,other));
        }) || offsets[0];
        b.style.transform='translate('+(sx+dx-24)+'px,'+(sy+dy-24)+'px)';
        placed.push([sx+dx-26,sy+dy-26,sx+dx+26,sy+dy+26])`)
        .replace('const s=pinSize(p);', 'const diameter=pinSize(p);const s=Math.max(24,diameter);')
        .replace("b.setAttribute('aria-label',p.kind", "b.firstElementChild.style.width=b.firstElementChild.style.height=diameter+'px';b.setAttribute('aria-label',p.kind");
    case 'brief-me-for-tomorrow/chatgpt.html':
      return html.replace('id="day"><h2>', 'id="day"><h2 id="day-heading">')
        .replace('id="people"><h2>', 'id="people"><h2 id="people-heading">')
        .replace('<nav><a href="#day"', '<nav aria-labelledby="day-heading"><a href="#day"')
        .replace('<nav><a href="#richard_burbage"', '<nav aria-labelledby="people-heading"><a href="#richard_burbage"');
    case 'portrait-of-the-year/claude.html':
      // A figure cannot take role=button. Keep the keyboard handlers and
      // caption grid on neutral containers, including the print selectors.
      return html.replace(/(<div class="meta" id="lb-when"><\/div>)[^]*?(<button class="close")/, '$1$2')
        .replace('</body>', () => '<script>' + readFileSync(new URL('./portrait-viewer.js', import.meta.url), 'utf8') + '</script></body>')
        .replace('aria-label="11 September. undefined: 11 September:', 'aria-label="11 September:')
        .replaceAll('class="scroll"', 'class="scroll" tabindex="0"')
        .replaceAll('figure.plate', 'div.plate')
        .replaceAll('<figure class="plate', '<div class="plate').replaceAll('</figure>', '</div>')
        .replaceAll('<figcaption>', '<div class="caption">').replaceAll('</figcaption>', '</div>')
        .replaceAll(' figcaption', ' .caption');
    case 'the-week-that-stopped/index.html':
      return html.replace(/<tr>(<th [^>]+><p><br><\/p><\/th>){2}<\/tr>/, '');
    case 'living-cells/index.html':
      return html.replaceAll('<aside class="drawer"', '<div class="drawer"').replaceAll('</aside>', '</div>')
        .replace('id="cellList" class="sr" role="list"', 'id="cellList" class="sr" role="group"')
        .replace("b.setAttribute('role', 'listitem');", '')
        .replace('<h2 id="inspT"></h2>', '<h2 id="inspT">' + label('day') + '</h2>');
    case 'three-objects-from-a-year/index.html':
      return html.replace(/(<button class="focustoggle"[^]+?<\/button>)<\/nav>/, '</nav>$1');
    default:
      return html;
  }
}

const galleryStyle = `
#exhibit-nav { position:fixed; right:0; top:35%; z-index:9999; margin:0; padding:0; font:14px/1.4 system-ui,sans-serif; text-align:right; color:#38291f; }
#exhibit-nav summary, #exhibit-nav div { box-sizing:border-box; width:fit-content; margin:0 0 0 auto; padding:8px 10px; background:#fffaf0; border:1px solid #a99b84; border-right:0; border-radius:10px 0 0 10px; box-shadow:0 2px 8px #20140320; }
#exhibit-nav summary { cursor:pointer; list-style:none; writing-mode:vertical-rl; font-size:12px; letter-spacing:.02em; padding:8px 4px; }
#exhibit-nav[open] summary { writing-mode:horizontal-tb; padding:8px 12px; }
#exhibit-nav a { color:#70400a; text-decoration:underline; display:block; padding:10px 0; font:inherit; }
#exhibit-nav div { max-width:min(16rem,85vw); text-align:left; }
#exhibit-nav.reading { position:static; display:flex; align-items:center; justify-content:center; gap:4px 16px; flex-wrap:wrap; padding:6px 12px; color:#38291f; background:#fffaf0; border-bottom:1px solid #a99b84; font:13px/1.4 system-ui,sans-serif; }
#exhibit-nav.reading a { padding:4px 0; }
@media print { #exhibit-nav, #exhibit-nav.reading {display:none} }`;

export function addReadingGuides(root) {
  const message = id => escape(websiteTextFor(SOURCE_LOCALE, 'site.' + id));
  const label = key => message('pagegallery.' + key);
  const gallery = message('chrome.gallery');
  const items = join(root, 'gallery/items');
  for (const file of readdirSync(items, { recursive: true })) {
    if (!file.endsWith('.html')) continue;
    const path = join(items, file);
    const name = file.split(sep).join('/');
    const original = readFileSync(path, 'utf8');
    const href = '/' + relative(root, path).split(sep).map(encodeURIComponent).join('/') + '.txt';
    const overlay = immersive.has(name.split('/')[0]);
    const home = `<a href="/gallery">← ${gallery}</a>`;
    const download = `<a download="${escape(name.split('/').at(-1))}" href="${href}">${label('original')}</a>`;
    const nav = overlay
      ? `<details id="exhibit-nav"><summary>${gallery}</summary><div>${label('credit')}${home}${download}</div></details>`
      : `<div id="exhibit-nav" class="reading">${home}<span>${label('credit')}</span>${download}</div>`;
    const style = `<style>${galleryStyle}\n@media screen { ${styles[name] || ''} }</style>`;
    // Some exhibits include their own stylesheet inside the body.
    let html = repair(name, original, label).replace('</body>', () => style + (overlay ? nav : '') + '</body>');
    if (!overlay) html = html.replace(/<body\b[^>]*>/i, tag => tag + nav);
    if (!html.includes(nav) || !html.includes(style)) throw new Error('Missing exhibit markup in ' + name);
    writeFileSync(path + '.txt', original);
    writeFileSync(path, html);
  }

  for (const slug of historical) {
    const path = join(root, 'blog', slug, 'index.html');
    const html = readFileSync(path, 'utf8');
    const marker = '<article class="blog-article">';
    if (!html.includes(marker)) throw new Error('Missing article in ' + slug);
    const guide = `<aside class="blog-back" style="padding-bottom:1em;margin-bottom:1.2em;border-bottom:1px solid currentColor;font-size:.92em">${message('blog.current')} <a href="/install">${message('chrome.setupsteps')}</a> · <a href="/integrate#connect">${message('pageintegrate.connectanagent')}</a></aside>`;
    writeFileSync(path, html.replace(marker, () => guide + '\n                    ' + marker));
  }
}
