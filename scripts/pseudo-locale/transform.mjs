import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { FluentResource } from '../../i18n/generated/esm/vendor/fluent-bundle/index.js';

export const OPEN_BRACKET = '\u27e6'; // ⟦
export const CLOSE_BRACKET = '\u27e7'; // ⟧
export const LEGAL_OPEN = '\u2063'; // invisible separator (text-scan pass only)
export const LEGAL_CLOSE = '\u2064'; // invisible plus (text-scan pass only)

// Public fixed marks that stay verbatim (never vowel-doubled or bracketed).
export const FIXED_MARKS = ['solstone.me', 'solstone', 'sol pbc', 'vit'];

const VOWEL_MAP = {
  a: 'áá',
  e: 'éé',
  i: 'íí',
  o: 'óó',
  u: 'úú',
  A: 'ÁÁ',
  E: 'ÉÉ',
  I: 'ÍÍ',
  O: 'ÓÓ',
  U: 'ÚÚ',
};

const FIXED_MARK_RE = new RegExp(
  `\\b(${FIXED_MARKS.map((m) => m.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})\\b`,
  'g',
);

export function decodeHexKey(resourceKey) {
  if (!resourceKey.startsWith('m') || !/^[0-9a-f]+$/.test(resourceKey.slice(1))) {
    return null;
  }
  return Buffer.from(resourceKey.slice(1), 'hex').toString('utf8');
}

export function loadMessageMeta(repoRoot, id) {
  try {
    return JSON.parse(readFileSync(join(repoRoot, 'i18n/catalog/meta', `${id}.json`), 'utf8'));
  } catch {
    return null;
  }
}

export function accentExpand(text) {
  return text.replace(/[aeiouAEIOU]/g, (ch) => VOWEL_MAP[ch] ?? ch);
}

function wrapSegment(segment) {
  if (!/[A-Za-z]/.test(segment)) return segment;
  const lead = segment.match(/^\s*/)[0];
  const trail = segment.match(/\s*$/)[0];
  const core = segment.slice(lead.length, segment.length - trail.length);
  if (!core || !/[A-Za-z]/.test(core)) return segment;
  return `${lead}${OPEN_BRACKET}${accentExpand(core)}${CLOSE_BRACKET}${trail}`;
}

function transformCellText(raw) {
  if (!raw || !/[A-Za-z]/.test(raw)) return [raw];
  const out = [];
  let cursor = 0;
  FIXED_MARK_RE.lastIndex = 0;
  for (const match of raw.matchAll(FIXED_MARK_RE)) {
    const start = match.index;
    const before = raw.slice(cursor, start);
    if (before) out.push(wrapSegment(before));
    out.push(match[0]);
    cursor = start + match[0].length;
  }
  const tail = raw.slice(cursor);
  if (tail) out.push(wrapSegment(tail));
  return out;
}

// Transform a single Fluent text node into bracketed, vowel-expanded segments
// while preserving fixed public marks verbatim outside the brackets.
// Markdown rows are split on delimiters so <strong>/<code>/<td> tags never sever ⟦...⟧.
function transformTextNode(raw, { isMarkdown = false, markLegal = false } = {}) {
  if (!raw || !/[A-Za-z]/.test(raw)) return [raw];
  if (markLegal) {
    return [`${LEGAL_OPEN}${raw}${LEGAL_CLOSE}`];
  }
  if (isMarkdown) {
    // Split on pipe cells, bold/italic markers, inline code ticks, filenames,
    // markdown links (including Fluent-split `[label](` prefixes), and URLs so
    // HTML tags emitted by markdown.mjs never split an open/close ⟦...⟧ pair.
    const parts = raw.split(/(\||\*\*|(?<!\*)\*(?!\*)|`[^`]+`|\[[^\]]+\]\([^)]+\)|\[[^\]]+\]\(|solpbc\.org\/contact|\b(?:dayground\.(?:md|js|json)|mark\.svg)\b)/g);
    const out = [];
    for (const part of parts) {
      if (!part) continue;
      if (part === '|' || part === '**' || part === '*'
        || part === 'solpbc.org/contact'
        || /^(?:dayground\.(?:md|js|json)|mark\.svg)$/.test(part)
        || (part.startsWith('`') && part.endsWith('`'))) {
        out.push(part);
      } else if (/^\[[^\]]+\]\([^)]+\)$/.test(part)) {
        const m = part.match(/^\[([^\]]+)\]\(([^)]+)\)$/);
        out.push('[', ...transformCellText(m[1]), `](${m[2]})`);
      } else if (/^\[[^\]]+\]\($/.test(part)) {
        const m = part.match(/^\[([^\]]+)\]\($/);
        out.push('[', ...transformCellText(m[1]), '](');
      } else {
        out.push(...transformCellText(part));
      }
    }
    return out;
  }
  return transformCellText(raw);
}

function ftlStringLiteral(value) {
  const escaped = value
    .replaceAll('\\', '\\\\')
    .replaceAll('"', '\\"')
    .replaceAll('\n', '\\u000a')
    .replaceAll('\r', '\\u000d');
  return `{ "${escaped}" }`;
}

function serializeExpr(expr) {
  switch (expr.type) {
    case 'var':
      return `{ $${expr.name} }`;
    case 'str':
      return ftlStringLiteral(expr.value);
    case 'num':
      return `{ ${expr.value} }`;
    case 'func': {
      const args = (expr.args || []).map((arg) => {
        if (arg.type === 'var') return `$${arg.name}`;
        if (arg.type === 'str') return `"${arg.value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"`;
        if (arg.type === 'num') return formatNum(arg);
        if (arg.type === 'narg') {
          const val = arg.value.type === 'num'
            ? formatNum(arg.value)
            : arg.value.type === 'str'
              ? `"${arg.value.value}"`
              : String(arg.value.value);
          return `${arg.name}: ${val}`;
        }
        throw new Error(`Unsupported Fluent function arg type: ${arg.type}`);
      });
      return `{ ${expr.name}(${args.join(', ')}) }`;
    }
    case 'select': {
      const selector = expr.selector.type === 'var'
        ? `$${expr.selector.name}`
        : serializeBareExpr(expr.selector);
      const variants = expr.variants.map((variant, idx) => {
        const star = idx === expr.star ? '*' : '';
        const key = variant.key.value;
        const body = serializePattern(variant.value, true);
        return `    ${star}[${key}] ${body}`;
      });
      return `{ ${selector} ->\n${variants.join('\n')}\n}`;
    }
    default:
      throw new Error(`Unsupported Fluent AST node type: ${expr.type}`);
  }
}

function serializeBareExpr(expr) {
  const wrapped = serializeExpr(expr);
  return wrapped.slice(2, -2);
}

function formatNum(num) {
  if (typeof num.value === 'number' && num.precision > 0) {
    return num.value.toFixed(num.precision);
  }
  return String(num.value);
}

function serializePattern(pattern, transformed = false, opts = {}) {
  const parts = Array.isArray(pattern) ? pattern : [pattern];
  const tokens = [];
  for (const part of parts) {
    if (typeof part === 'string') {
      if (transformed || opts.markLegal) {
        tokens.push(...transformTextNode(part, opts));
      } else {
        tokens.push(part);
      }
    } else if (part && typeof part === 'object') {
      if (part.type === 'select') {
        const selector = part.selector.type === 'var'
          ? `$${part.selector.name}`
          : serializeBareExpr(part.selector);
        const variants = part.variants.map((variant, idx) => {
          const star = idx === part.star ? '*' : '';
          const key = variant.key.value;
          const body = serializePattern(variant.value, transformed, opts);
          return `    ${star}[${key}] ${body}`;
        });
        tokens.push(`{ ${selector} ->\n${variants.join('\n')}\n}`);
      } else if (opts.markLegal && part.type === 'str') {
        tokens.push(ftlStringLiteral(`${LEGAL_OPEN}${part.value}${LEGAL_CLOSE}`));
      } else {
        tokens.push(serializeExpr(part));
      }
    }
  }
  if (!tokens.length) return '{ "" }';
  // Protect leading or trailing whitespace so the Fluent parser retains it.
  if (typeof tokens[0] === 'string' && /^\s/.test(tokens[0])) {
    const lead = tokens[0].match(/^\s+/)[0];
    const rest = tokens[0].slice(lead.length);
    tokens[0] = rest;
    tokens.unshift(ftlStringLiteral(lead));
  }
  const lastIdx = tokens.length - 1;
  if (typeof tokens[lastIdx] === 'string' && /\s$/.test(tokens[lastIdx])) {
    const trail = tokens[lastIdx].match(/\s+$/)[0];
    const head = tokens[lastIdx].slice(0, -trail.length);
    tokens[lastIdx] = head;
    tokens.push(ftlStringLiteral(trail));
  }
  return tokens
    .map((tok) => {
      if (tok.startsWith('{ ')) return tok;
      if (/[{}]/.test(tok)) return ftlStringLiteral(tok);
      return tok;
    })
    .join('');
}

function escapeRegExp(s) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function stripMarkdownMarkup(text) {
  return text
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
    .replace(/\*\*([^*]+)\*\*/g, '$1')
    .replace(/\*([^*\n]+)\*/g, '$1');
}

// Build exact full-message regex matchers for risk=legal / risk=statutory messages.
// Unlike adding raw text fragments to a global allowlist, whole-message regexes
// cannot accidentally swallow short UI words like "your", "month", "cancel", or "you".
function compileLegalRegexes(pattern, meta, { isTerms = false } = {}) {
  const parts = Array.isArray(pattern) ? pattern : [pattern];
  const slots = new Map((meta?.protected_slots || []).map((s) => [s.name, s.value]));
  let full = '';
  for (const part of parts) {
    if (typeof part === 'string') {
      full += part;
    } else if (part && typeof part === 'object') {
      if (part.type === 'var') {
        const val = slots.get(part.name);
        if (typeof val === 'string') {
          full += val.startsWith('<') ? '\u0000' : val;
        } else {
          full += '\u0001';
        }
      } else if (part.type === 'str') {
        full += part.value;
      }
    }
  }
  const regexes = [];
  // Split at HTML tag boundaries (\u0000) so inline <strong>/<a> links match clause-by-clause.
  const segments = full.split('\u0000');
  for (const rawSeg of segments) {
    const cleaned = decodeHtmlEntities(isTerms ? stripMarkdownMarkup(rawSeg) : rawSeg).trim();
    if (!cleaned || !/[A-Za-z]{2,}/.test(cleaned)) continue;
    // Skip very short non-terms fragments so ordinary UI words are never swallowed.
    if (!isTerms && cleaned.replace(/[\u0001\s]/g, '').length < 18) continue;
    const body = cleaned
      .split('\u0001')
      .map((chunk) => escapeRegExp(chunk).replace(/\s+/g, '\\s+'))
      .join('[^\\n]{0,80}');
    const lead = /^[A-Za-z]/.test(cleaned) ? '(?<![A-Za-z])' : '';
    const trail = /[A-Za-z]$/.test(cleaned) ? '(?![A-Za-z])' : '';
    regexes.push(new RegExp(`${lead}${body}${trail}`, 'g'));
  }
  return regexes;
}

function collectStringLiterals(pattern, out) {
  const parts = Array.isArray(pattern) ? pattern : [pattern];
  for (const part of parts) {
    if (part && typeof part === 'object') {
      if (part.type === 'str') out.add(part.value);
      else if (part.type === 'select') {
        for (const variant of part.variants) collectStringLiterals(variant.value, out);
      }
    }
  }
}

// Transform an entire generated CATALOGS['en-US'] FTL string into an en-XA FTL
// string before placeholder interpolation. Messages with risk legal/statutory
// remain in English (matching production behavior). When markLegal=true (text-scan
// pass), legal/statutory text nodes are delimited with invisible markers so the
// validator verifies every single unbracketed word without global allowlists.
export function transformCatalogFtl(sourceFtl, repoRoot, { markLegal = false } = {}) {
  const res = new FluentResource(sourceFtl);
  const lines = [];
  const legalIds = new Set();
  const protectedLiterals = new Set();
  const stats = {
    total: 0,
    transformed: 0,
    keptEnglishLegal: 0,
    keptEnglishStatutory: 0,
    stringMessages: 0,
    arrayMessages: 0,
    selectMessages: 0,
  };

  for (const msg of res.body) {
    stats.total += 1;
    const id = decodeHexKey(msg.id);
    const meta = id ? loadMessageMeta(repoRoot, id) : null;
    const risk = meta?.risk ?? 'routine';
    const isString = typeof msg.value === 'string';
    if (isString) stats.stringMessages += 1;
    else stats.arrayMessages += 1;
    if (Array.isArray(msg.value) && msg.value.some((el) => el && typeof el === 'object' && el.type === 'select')) {
      stats.selectMessages += 1;
    }

    collectStringLiterals(msg.value, protectedLiterals);

    const keepEnglish = risk === 'legal' || risk === 'statutory';
    if (keepEnglish) {
      if (risk === 'legal') stats.keptEnglishLegal += 1;
      else stats.keptEnglishStatutory += 1;
      if (id) legalIds.add(id);
    } else {
      stats.transformed += 1;
    }

    const isMarkdown = Boolean(id && (id.startsWith('site.daygroundtables.') || id.startsWith('site.daygroundspec.')));
    const serialized = serializePattern(msg.value, !keepEnglish, {
      isMarkdown,
      markLegal: keepEnglish && markLegal,
    });
    lines.push(`${msg.id} = ${serialized}`);
  }

  const pseudoFtl = `${lines.join('\n\n')}\n`;
  const reparsed = new FluentResource(pseudoFtl);
  if (reparsed.body.length !== res.body.length) {
    throw new Error(`en-XA FTL round-trip mismatch: ${reparsed.body.length} != ${res.body.length}`);
  }

  return { pseudoFtl, legalIds, protectedLiterals, stats };
}

export function buildCatalogModuleSource(pseudoFtl) {
  return `export const CATALOGS = {\n  "en-US": ${JSON.stringify(pseudoFtl)},\n};\n`;
}

export function decodeHtmlEntities(input) {
  return String(input)
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(Number(dec)))
    .replace(/&nbsp;/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&middot;/g, '·')
    .replace(/&mdash;/g, '—')
    .replace(/&ndash;/g, '–')
    .replace(/&hellip;/g, '…')
    .replace(/&rarr;/g, '→')
    .replace(/&larr;/g, '←')
    .replace(/&nearr;/g, '↗')
    .replace(/&copy;/g, '©');
}

// Surgical token/phrase allowlist: fixed marks, OS/store/tool names, technical
// acronyms, language autonyms, and distinctive synthetic test fixture identifiers.
// Never add ordinary English UI words here.
export const SURGICAL_ALLOWLIST_PHRASES = [
  ...FIXED_MARKS,
  'solstone.app',
  'services.solstone.app',
  'trust.solstone.app',
  'support.solstone.app',
  'updates.solstone.app',
  'link.solstone.app',
  'williams-journal.org',
  'solpbc.org',
  'github.com',
  'support@solstone.app',
  'security@solpbc.org',
  'Microsoft Azure',
  'Google Play',
  'App Store',
  'Connect IQ',
  'Safari',
  'Chrome Web Store',
  'Firefox',
  'Firefox Add-ons',
  'Edge',
  'Brave',
  'ChatGPT',
  'Claude',
  'Codex',
  'Gemini',
  'ElevenLabs',
  'Thunderbolt',
  'Web Tiles',
  'Parakeet',
  'parakeet-tdt-0.6b-v3',
  'AMD SEV-SNP',
  'NVIDIA H100',
  'WebAuthn',
  'OAuth',
  'MCP',
  'DNS',
  'HTTPS',
  'TLS',
  'SSH',
  'API',
  'CSV',
  'PDF',
  'STL',
  'JSON',
  'SHA',
  'UTC',
  'GB',
  'MB',
  'KB',
  'TB',
  'SVG',
  'PNG',
  'RPM',
  'DEB',
  'DMG',
  'APK',
  'EXE',
  'AppImage',
  'ARM',
  'arm',
  'x86',
  'macOS',
  'iOS',
  'iPadOS',
  'Wear OS',
  'Android',
  'Windows',
  'Linux',
  'Ubuntu',
  'Debian',
  'Fedora',
  'Bluetooth',
  'WiFi',
  'Comfortaa',
  'Inter',
  'SF Mono',
  'Menlo',
  'rclone',
  'restic',
  'English',
  'Deutsch',
  'español',
  'Latinoamérica',
  'français',
  'italiano',
  // Distinctive synthetic test fixture tokens (never ordinary UI English words)
  'FixtureOwner',
  'FixtureDevice',
  'FixtureJournal',
  'FixtureSubject',
  'FixtureMessage',
  'FixtureSummary',
  'FixtureReason',
  'FixtureTicket',
  'FixturePlan',
  'fixture-alpha.example',
  'fixture-host.example',
  'fixture-alpha',
  'fixture-beta',
  'fixture-op',
  'fixture-req',
  'fixture-ticket',
  'fixture-account-id',
  'fixture-log.txt',
  'fixture@example.invalid',
  'fixture.solstone.me',
  'afoot·unfixed',
];

export function parseBracketedRuns(text) {
  let xaDepth = 0;
  let legalDepth = 0;
  let balanced = true;
  const unbracketed = [];
  let current = '';
  for (const ch of text) {
    if (ch === OPEN_BRACKET) {
      if (xaDepth === 0 && legalDepth === 0) {
        if (current) unbracketed.push(current);
        current = '';
      } else if (xaDepth > 0) {
        balanced = false;
      }
      xaDepth += 1;
    } else if (ch === CLOSE_BRACKET) {
      if (xaDepth === 0) balanced = false;
      else xaDepth -= 1;
    } else if (ch === LEGAL_OPEN) {
      if (xaDepth === 0 && legalDepth === 0) {
        if (current) unbracketed.push(current);
        current = '';
      }
      legalDepth += 1;
    } else if (ch === LEGAL_CLOSE) {
      if (legalDepth === 0) balanced = false;
      else legalDepth -= 1;
    } else if (xaDepth === 0 && legalDepth === 0) {
      current += ch;
    }
  }
  if (xaDepth !== 0 || legalDepth !== 0) balanced = false;
  if (current) unbracketed.push(current);
  return { balanced, unbracketed };
}

function stripAllowedRuns(rawChunk, phrases, regexes) {
  let text = rawChunk;
  // Whole-message legal/statutory disclosures run first so embedded marks match intact.
  for (const re of regexes) {
    re.lastIndex = 0;
    text = text.replace(re, ' ');
  }
  text = text
    .replace(/https?:\/\/[^\s<>)"']+/g, ' ')
    .replace(/mailto:[^\s<>)"']+/g, ' ')
    .replace(/solstone:\/\/[^\s<>)"']+/g, ' ')
    .replace(/updates\.solstone\.app\/solstone-android\/release\/<version>\/SHA256SUMS/g, ' ')
    .replace(/solstone-android-<version>\.apk/g, ' ')
    .replace(/updates\.solstone\.app\/[^\s<>)"']+/g, ' ')
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, ' ')
    .replace(/\b(?:did|at):[A-Za-z0-9._:/%-]+/g, ' ')
    .replace(/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi, ' ')
    .replace(/\b[0-9a-f]{16,64}\b/gi, ' ')
    .replace(/\b#[0-9a-f]{3,8}\b/gi, ' ')
    .replace(/\bv?\d+\.\d+(?:\.\d+)*(?:-[A-Za-z0-9._-]+)?\b/g, ' ')
    .replace(/(?:^|\s)\/[A-Za-z0-9._/:*+-]+/g, ' ');

  for (const phrase of phrases) {
    if (!phrase || phrase.length < 2) continue;
    const lead = /^[A-Za-z]/.test(phrase) ? '(?<![A-Za-z])' : '';
    const trail = /[A-Za-z]$/.test(phrase) ? '(?![A-Za-z])' : '';
    const re = new RegExp(`${lead}${escapeRegExp(phrase)}${trail}`, 'g');
    text = text.replace(re, ' ');
  }
  return text;
}

export function buildAllowlist(protectedLiterals, legalRegexes = [], extra = []) {
  const set = new Set([...SURGICAL_ALLOWLIST_PHRASES, ...extra]);
  for (const lit of protectedLiterals) {
    const clean = decodeHtmlEntities(lit).trim();
    if (!clean || clean.startsWith('<')) continue;
    if (/[A-Za-z]{2,}/.test(clean)) set.add(clean);
  }
  const phrases = [...set].sort((a, b) => b.length - a.length);
  return { phrases, regexes: legalRegexes };
}

export function findUnbracketedDefects(text, allowlist) {
  const decoded = decodeHtmlEntities(text);
  const issues = [];
  if (decoded.includes('[[i18n:')) {
    issues.push({ kind: 'unrendered-token', sample: decoded.match(/\[\[i18n:[^\]]*\]\]/)?.[0] || '[[i18n:' });
  }
  const { balanced, unbracketed } = parseBracketedRuns(decoded);
  if (!balanced) {
    issues.push({ kind: 'unbalanced-brackets', sample: decoded.trim().slice(0, 140) });
  }
  const phrases = Array.isArray(allowlist) ? allowlist : allowlist.phrases;
  const regexes = Array.isArray(allowlist) ? [] : allowlist.regexes;
  const rawMatches = [];
  for (const chunk of unbracketed) {
    const scrubbed = stripAllowedRuns(chunk, phrases, regexes);
    for (const m of scrubbed.matchAll(/[A-Za-z]{2,}(?:[_'-][A-Za-z0-9]+)*/g)) {
      rawMatches.push(m[0]);
    }
  }
  if (rawMatches.length) {
    issues.push({
      kind: 'unbracketed-run',
      tokens: rawMatches,
      sample: decoded.trim().replace(/\s+/g, ' ').slice(0, 160),
    });
  }
  return issues;
}

export function extractHtmlSurfaces(html, { skipPre = false, skipCode = false } = {}) {
  const surfaces = [];
  const titleMatch = html.match(/<title\b[^>]*>([\s\S]*?)<\/title>/i);
  if (titleMatch && titleMatch[1].trim()) {
    surfaces.push({ kind: 'title', text: titleMatch[1].trim() });
  }

  let bodyHtml = html
    .replace(/<!--[\s\S]*?-->/g, ' ')
    .replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, ' ')
    .replace(/<svg\b[^>]*>[\s\S]*?<\/svg>/gi, ' ')
    .replace(/<head\b[^>]*>[\s\S]*?<\/head>/gi, ' ');
  if (skipPre) {
    bodyHtml = bodyHtml.replace(/<pre\b[^>]*>[\s\S]*?<\/pre>/gi, ' ');
  }
  if (skipCode) {
    bodyHtml = bodyHtml.replace(/<code\b[^>]*>[\s\S]*?<\/code>/gi, ' ');
  }

  const tagRe = /<[a-zA-Z][^>]*>/g;
  const attrRe = /\b(placeholder|aria-label|title|alt)\s*=\s*(?:"([^"]*)"|'([^']*)')/gi;
  for (const tag of bodyHtml.matchAll(tagRe)) {
    for (const attr of tag[0].matchAll(attrRe)) {
      const value = (attr[2] ?? attr[3] ?? '').trim();
      if (value) {
        surfaces.push({ kind: `attr:${attr[1].toLowerCase()}`, text: value });
      }
    }
  }

  // Keep inline tags joined so LEGAL_OPEN/LEGAL_CLOSE or ⟦...⟧ spanning <strong>/<a> stay balanced.
  const blockBroken = bodyHtml.replace(/<\/?(?:a|strong|em|b|i|code|span|small|sup|sub|mark|abbr)\b[^>]*>/gi, ' ');
  const textOnly = blockBroken.replace(/<[^>]+>/g, '\n');
  for (const line of textOnly.split('\n')) {
    const trimmed = line.trim();
    if (trimmed) surfaces.push({ kind: 'text', text: trimmed });
  }

  return surfaces;
}

export function scanHtml(html, allowlist, { skipPre = false, skipCode = false, route = '' } = {}) {
  const findings = [];
  const surfaces = extractHtmlSurfaces(html, { skipPre, skipCode });
  for (const item of surfaces) {
    for (const issue of findUnbracketedDefects(item.text, allowlist)) {
      findings.push({ route, surface: item.kind, ...issue });
    }
  }
  return findings;
}
