// The privacy policy lives on solpbc.org, one page per language it has been published in.
// Add a language here only once https://solpbc.org/<slug>/privacy answers with its Content-Language.
export const PRIVACY_LOCALES = Object.freeze(['de', 'es-419', 'fr', 'hi', 'id', 'it', 'ja', 'ko', 'my', 'pt-BR', 'te', 'th', 'zh-Hans']);

// The slug a reader's privacy links should carry, or null to leave the bare address, which follows
// the browser. A language the reader chose wins over the one a step of the page falls back to.
export function privacySlug(locale, chosenSlug = null, published = PRIVACY_LOCALES) {
  const slug = chosenSlug ?? locale.toLowerCase();
  if (published.some((entry) => entry.toLowerCase() === slug)) return slug;
  return chosenSlug === 'en' ? 'en' : null;
}

// Point every privacy link on a rendered page at that language, keeping its #fragment.
export function withPrivacyLanguage(html, slug) {
  if (!slug) return html;
  return html.replace(/href="https:\/\/solpbc\.org\/privacy(?=["#])/g, () => `href="https://solpbc.org/${slug}/privacy`);
}
