// Exercise translated contracts even when no reviewed set is packaged yet.
// Use an unmistakable button label and the real generated templates and arguments.
import { vi } from 'vitest';

vi.mock('../../i18n/generated/terms-locales.mjs', async (original) => ({
  ...await original(),
  WITHDRAWAL_LOCALES: ['es-419'],
  CANCEL_LOCALES: ['es-419', 'hi'],
  CHECKOUT_LOCALES: ['es-419'],
}));

vi.mock('../../i18n/generated/esm/account/api.mjs', async (original) => {
  const api = await original();
  return { ...api, render(locale, id, ...args) {
    if (locale === 'es-419' || locale === 'hi') {
      if (id === 'account.portal.withdrawfromcontracthere2') return 'TEST-WITHDRAW';
      if (id === 'account.cancel.cancelcontractshere') return 'TEST-CANCEL';
      if (id === 'account.cancel.cancelnow') return 'TEST-CONFIRM';
      if (id === 'account.portal.startmyservicenow') return 'TEST-START';
      if (id === 'account.portal.english.notice.withwithdrawalcancelcheckout') return 'TEST-POLICY';
      if (id === 'account.portal.english.notice.withcancel') return 'TEST-CHECKOUT';
    }
    return api.render(locale, id, ...args);
  } };
});
