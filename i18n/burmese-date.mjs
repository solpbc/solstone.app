// Cloudflare's Workers runtime omits Burmese ICU date data and falls back to English.
// Format UTC dates in the Burmese form used across the portal and release notes, with
// ordinary ASCII digits and no leading zero on the day: "2027 ခုနှစ် ဇန်နဝါရီ 8 ရက်".
const BURMESE_MONTHS = Object.freeze([
  'ဇန်နဝါရီ',
  'ဖေဖော်ဝါရီ',
  'မတ်',
  'ဧပြီ',
  'မေ',
  'ဇွန်',
  'ဇူလိုင်',
  'ဩဂုတ်',
  'စက်တင်ဘာ',
  'အောက်တိုဘာ',
  'နိုဝင်ဘာ',
  'ဒီဇင်ဘာ',
]);

export function formatBurmeseDate(date) {
  return `${date.getUTCFullYear()} ခုနှစ် ${BURMESE_MONTHS[date.getUTCMonth()]} ${date.getUTCDate()} ရက်`;
}
