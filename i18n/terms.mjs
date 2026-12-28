import { noticeId, STRIPE_LOCALES } from './contracts.mjs';
import { checkRow, messages } from './rows.mjs';

// The services Terms are shown in a language only when the whole document is translated.
// The notice that stops naming them as English travels with them, so the two always agree.
export const TERMS_PREFIX = 'account.terms.';
export const TERMS_NOTICE = 'account.portal.english.notice.withterms';

// A missing row compiles to English text, so the portal can't tell. Count current translations here.
export function termsLocales({ source_locale: source, messages }) {
  const needed = messages.filter(({ id }) => id.startsWith(TERMS_PREFIX) || id === TERMS_NOTICE);
  return coverage(source, needed);
}

// The checkout prompt is shown alongside withdrawal messages but belongs to checkout.
// The shorter notice arrives with the first translation, including its English source.
export const WITHDRAWAL_NOTICE = 'account.portal.english.notice.withwithdrawal';
const withdrawalExtras = [
  'account.portal.withdrawfromcontracthere2',
  'account.portal.confirmwithdrawal',
  'account.portal.wekeepyourencryptedbackupcopyfor',
  WITHDRAWAL_NOTICE,
];

// `partial` names a language that has the shorter notice, so its step was meant to be translated.
export function withdrawalLocales({ source_locale: source, messages: all }, terms) {
  const needed = all.filter(({ id }) => id.startsWith('account.withdrawal.')
    && id !== 'account.withdrawal.tickstartmyservicenowcontinue');
  const byId = new Map(all.map((row) => [row.id, row]));
  for (const id of withdrawalExtras) {
    const row = byId.get(id);
    if (!row) return { complete: [], partial: [] };
    needed.push(row);
  }
  const notice = (id, locale) => byId.get(id).translations.find((row) => row.locale === locale)?.branches;
  const { complete, partial } = coverage(source, needed);
  return {
    complete: complete.filter((locale) => terms.includes(locale)
      && JSON.stringify(notice(WITHDRAWAL_NOTICE, locale)) !== JSON.stringify(notice(TERMS_NOTICE, locale))),
    partial: partial.filter(({ locale }) => notice(WITHDRAWAL_NOTICE, locale)),
  };
}

function coverage(source, needed) {
  const counts = {};
  for (const { translations } of needed) {
    for (const { locale } of translations) {
      if (locale !== source) counts[locale] = (counts[locale] ?? 0) + 1;
    }
  }
  const locales = Object.keys(counts).sort();
  return {
    complete: locales.filter((locale) => counts[locale] === needed.length),
    partial: locales.filter((locale) => counts[locale] < needed.length)
      .map((locale) => ({ locale, have: counts[locale], need: needed.length })),
  };
}

// `source` is the English FTL, `slots` gives a message's slot values by name, and `existing`
// is the language's other FTL files joined.
export function termsFtl({ source, slots, existing, rows, notice }) {
  const english = new Map([...messages(source)].filter(([id]) => id.startsWith(TERMS_PREFIX)));
  const seen = new Set();
  for (const row of rows) {
    if (!english.has(row.id)) throw new Error(`Not a Terms message: ${row.id}`);
    if (seen.has(row.id)) throw new Error(`Repeated: ${row.id}`);
    seen.add(row.id);
    checkRow(row, english.get(row.id), slots);
  }
  const missing = [...english.keys()].filter((id) => !seen.has(id));
  if (missing.length) throw new Error(`Missing ${missing.length}: ${missing.join(', ')}`);
  if (typeof notice !== 'string' || !notice.trim() || notice.includes('\n')) throw new Error('Expected one line for the notice');
  if (existing.split('\n').some((line) => line.endsWith(` = ${notice}`))) {
    throw new Error('That notice line is already in use, so it may still name the Terms');
  }
  return [`${TERMS_NOTICE} = ${notice}`, ...rows.map(({ id, tr }) => `${id} = ${tr}`)].join('\n\n') + '\n';
}

// Explicit lists also catch a missing source message. The rest of these namespaces
// include unrelated controls and emails that always go out in English.
const plans = [
  'account.billing.month',
  'account.billing.year',
  'account.renewal.confidentialprocessing',
  'account.renewal.encryptedbackup',
  'account.renewal.privatenetwork',
];
export const cancelMessages = [
  ...plans,
  'account.cancel.acancellationofyoursubscriptioneverytoendon',
  'account.cancel.afteritstopswekeepyourencryptedbackupcopyfor30',
  'account.cancel.alreadysettoendon',
  'account.cancel.backuperase.billingstillonpaidnoneleft',
  'account.cancel.cancelcontractshere',
  'account.cancel.cancelnow',
  'account.cancel.changedyourmindsubscribeagainanytimefromservic',
  'account.cancel.deletion.ifyoupayforaservicenothingrenewswhileyoursigni',
  'account.cancel.endson',
  'account.cancel.from',
  'account.cancel.itsdetailsdidntload',
  'account.cancel.keepsworkinguntilthenstopsanditwontrenew',
  'account.cancel.received',
  'account.cancel.stoppedwhenyoucanceledanditwontrenew',
  'account.cancel.terms.n1cancelanytimewithnomorestepsthanittooktosubsc',
  'account.cancel.terms.n1ifyoupayitrenewsuntilyoucancelandcancelingisa',
  'account.cancel.terms.n1turningitoff2turnitofffromthejournalanytimean',
  'account.cancel.terms.n1turningitoffandhowquicklythattakeseffect2turn',
  'account.cancel.terms.n1whenthe72hoursareupitendsyoursubscriptions2ev',
  'account.cancel.theaddressyouresignedinwiththisconfirmationgoe',
  'account.cancel.thissigninhasnoemailaddressto',
  'account.cancel.wellansweryourreasonandwhetherwerefundmore',
  'account.cancel.wereceivedyourcancellationkeepthisemailit',
  'account.cancel.wererefundingforthewholeleftthesamewayyoupaidw',
  'account.cancel.whathappensnow',
  'account.cancel.whatyousentus2',
  'account.cancel.withdrawal.the14daystowithdrawfromsrenewalonareoveryoucan',
  'account.cancel.withdrawal.youcanstillwithdrawfromthisrenewaluntiltheendo',
  'account.cancel.withdrawal.youcanstillwithdrawuntiltheendofthe14thdayafte',
  'account.cancel.youcanstillwithdrawforafullrefunduntiltheendof',
  'account.cancel.yougaveaseriousreason',
  'account.cancel.yoursolstonemeaddressstaysreservedforyouandsub',
  'account.cancel.yoursubscriptiondetailsdidntloadtryagain',
  'account.cancel.yoursubscriptionendson',
  'account.portal.attheendofthisplanyear',
  'account.portal.back',
  'account.portal.cancel',
  'account.portal.cancelcontinue',
  'account.portal.cancelforaseriousreasonsuchassomethingwedidwro',
  'account.portal.cancelyoursubscription',
  'account.portal.foraseriousreason',
  'account.portal.itendson',
  'account.portal.itendsontheearliestanordinarycancelcan',
  'account.portal.itendsontheearliestitcan',
  'account.portal.itendstodaywellansweryourreasonandwhetherweref',
  'account.portal.keepsworkinguntilthenandwerefundwholethesamewa',
  'account.portal.keepsworkinguntilthentheendoftheperiodyouvepai',
  'account.portal.month',
  'account.portal.months',
  'account.portal.savethispage',
  'account.portal.signedinas',
  'account.portal.subscriptioneveryboughton',
  'account.portal.tellusthereason',
  'account.portal.today',
  'account.portal.wellsendtheconfirmationto',
  'account.portal.wereceivedyourcancellationon',
  'account.portal.werefund',
  'account.portal.werefundthewholemonthslefteitherway',
  'account.portal.weveemailedyouacopy',
  'account.portal.yourecancelingevery',
  'account.portal.yournameoptionalitgoesonlyintoyourconfirmation',
  'account.renewal.questionssupportsolstoneapp',
];
export const checkoutMessages = [
  ...plans,
  'account.checkout.beforeyousubscribethekeyfacts',
  'account.checkout.end',
  'account.checkout.endaway',
  'account.checkout.itcontinuesuntilyouenditserviceisasubscription',
  'account.checkout.mailcancel',
  'account.checkout.mailwithdraw',
  'account.checkout.onyourservicepagethere',
  'account.checkout.renewal',
  'account.checkout.renewalremindersannual60to70daysandagain35to40',
  'account.checkout.thedetailsareinthetermswitheverythingelseservi',
  'account.checkout.thekeyfacts',
  'account.checkout.theleastyoullpayispriceforthefirstintervalunle',
  'account.checkout.whatyoupaypriceeveryintervaltaxincludedannualt',
  'account.checkout.withdraw',
  'account.checkout.youcanchangeyourmindyoucanwithdrawforafullrefu',
  'account.checkout.yourplancoversonejournalandevery',
  'account.portal.imaskingsolpbcstartthis',
  'account.portal.startmyservicenow',
  'account.renewal.address',
  'account.renewal.annualeachrenewalgivesyou14moredaystowithdrawc',
  'account.renewal.boughtbackupwithoutsigningin',
  'account.renewal.boughtwithoutsigningin',
  'account.renewal.date',
  'account.renewal.iherebygivenoticethatiwithdrawfrommycontractfo',
  'account.renewal.itrenewsonitsownattheendofeachintervalservicer',
  'account.renewal.name',
  'account.renewal.orderedonpurchasedate',
  'account.renewal.paymentreturnedcovered',
  'account.renewal.paymentreturnedother',
  'account.renewal.paymentreturnedspb',
  'account.renewal.paymentreturnedspp',
  'account.renewal.paymentreturnedsubject',
  'account.renewal.questionssupportsolstoneapp2',
  'account.renewal.signatureonlyifyousendthison',
  'account.renewal.solpbc16095east109thplacecommerce',
  'account.renewal.theplanservicepriceeveryinterval',
  'account.renewal.whowearesolpbc16095east109thplacecommercecityc',
  'account.renewal.withdrawalformfillthisinandsend',
  'account.renewal.youjustsubscribedtoservicehereswhatthatmeansin2',
  'account.renewal.yourrightsifserviceisntasdescribedordoesntwork',
  'account.renewal.yourservicesubscriptionkeepthisforyourrecords',
  'account.services.paymonthly',
  'account.services.payyearly',
  'account.withdrawal.tickstartmyservicenowcontinue',
];
export const renewalMessages = [
  ...plans,
  'account.renewal.questionssupportsolstoneapp2',
  'account.renewal.yourservicesubscriptionrenewsonrenewaldate',
  'account.renewal.servicerenewsonrenewaldate',
  'account.renewal.boxtostopitrenewingcancelbycancelbydatebox',
  'account.renewal.remindermain',
  'account.renewal.monthlyifitrenewstheleastyoullpayisthatpricemo',
  'account.renewal.remindercancel',
  'account.renewal.reminderearly',
  'account.renewal.yourservicesubscriptionrenewedyoucancancelitfo',
  'account.renewal.youcancancelthisrenewalforafullrefunduntilthee',
  'account.renewal.yourservicesubscriptionhasrenewedandcontinuesf',
  'account.renewal.coolingoffwithdraw',
  'account.renewal.ifyouwithdrawservicestopsthatdayandwerefundeve',
  'account.renewal.coolingoffcancel',
];

export function contractLocales({ messages }, terms, withdrawal) {
  const rows = new Map(messages.map(({ id, translations }) =>
    [id, new Map(translations.map(({ locale, branches }) => [locale, JSON.stringify(branches)]))]));
  const cancel = [];
  const checkout = [];
  const renewal = [];
  for (const locale of terms) {
    const text = (id) => rows.get(id)?.get(locale);
    const withdraw = withdrawal.includes(locale);
    const notice = (c, p) => text(noticeId(withdraw, c, p));
    const ready = (ids, line) => line && line !== notice(false, false) && ids.every(text);
    const c = ready(cancelMessages, notice(true, false));
    const p = Object.hasOwn(STRIPE_LOCALES, locale) && ready(checkoutMessages, notice(false, true));
    const r = Object.hasOwn(STRIPE_LOCALES, locale) && renewalMessages.every(text);
    if (c) cancel.push(locale);
    const combined = notice(true, true);
    if (p && (!c || (combined && ![notice(false, false), notice(true, false), notice(false, true)].includes(combined)))) {
      checkout.push(locale);
    }
    if (r) renewal.push(locale);
  }
  return { cancel, checkout, renewal };
}

export const SITE_PRIVACY_ONLY_NOTICE = 'site.chrome.english.notice.privacyonly';
export const SITE_SOME_STEPS_NOTICE = 'site.chrome.english.notice.somesteps';

export function siteNoticeLocales({ source_locale: source, messages: all }, { terms, withdrawal, cancel, checkout }) {
  const translated = (id) => new Set(
    (all.find((row) => row.id === id)?.translations ?? [])
      .map(({ locale }) => locale)
      .filter((locale) => locale !== source),
  );
  const hasPrivacyOnly = translated(SITE_PRIVACY_ONLY_NOTICE);
  const hasSomeSteps = translated(SITE_SOME_STEPS_NOTICE);
  const withdrawalSet = new Set(withdrawal);
  const cancelSet = new Set(cancel);
  const checkoutSet = new Set(checkout);
  const privacyOnly = [];
  const someSteps = [];
  const missingPrivacyOnly = [];
  const missingSomeSteps = [];
  for (const locale of [...new Set(terms)].sort()) {
    if (locale === source) continue;
    const w = withdrawalSet.has(locale);
    const c = cancelSet.has(locale);
    const p = checkoutSet.has(locale);
    if (w && c && p) {
      if (hasPrivacyOnly.has(locale)) {
        privacyOnly.push(locale);
      } else {
        missingPrivacyOnly.push(locale);
        if (hasSomeSteps.has(locale)) someSteps.push(locale);
      }
    } else if (w || c || p) {
      if (hasSomeSteps.has(locale)) someSteps.push(locale);
      else missingSomeSteps.push(locale);
    }
  }
  return { privacyOnly, someSteps, missingPrivacyOnly, missingSomeSteps };
}
