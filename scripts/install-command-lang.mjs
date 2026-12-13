import { PACKAGED_LOCALES } from '../i18n/website.mjs';

// The copied install command stays as written until both live installer
// URLs honor SOLSTONE_INSTALL_LANG. Turning this on is a separate change,
// after those URLs have been checked.
export const installCommandLanguageActive = false;

const PACKAGED = new Set(PACKAGED_LOCALES);
const PIPE = 'https://solstone.app/install.sh | sh';

// Inserts the page locale in front of `sh` on each install.sh pipe.
// Other curls are left alone. A locale outside the packaged set is left alone.
// A second call finds no unprefixed pipe, so it does not insert twice.
export function prefixInstallCommands(html, locale) {
  if (typeof html !== 'string' || !PACKAGED.has(locale)) return html;
  const withLang = `https://solstone.app/install.sh | SOLSTONE_INSTALL_LANG=${locale} sh`;
  return html.split(PIPE).join(withLang);
}
