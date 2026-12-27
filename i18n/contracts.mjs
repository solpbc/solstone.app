// Stripe Checkout and the billing portal both have to support the language.
export const STRIPE_LOCALES = Object.freeze({
  de: 'de', 'es-419': 'es-419', fr: 'fr', id: 'id', it: 'it', ja: 'ja', ko: 'ko',
  'pt-BR': 'pt-BR', th: 'th', 'zh-Hans': 'zh',
});

export function noticeId(withdrawal, cancel, checkout) {
  const steps = [withdrawal && 'withdrawal', cancel && 'cancel', checkout && 'checkout'].filter(Boolean);
  return 'account.portal.english.notice.with' + (steps.join('') || 'terms');
}
