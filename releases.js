import { formatBurmeseDate } from './i18n/burmese-date.mjs';
import {
  PACKAGED_LOCALES,
  SOURCE_LOCALE,
  canonicalUrlFor,
  finalizeWebsitePage,
  localizedHref,
  websiteLocaleSlug,
  websiteTemplate,
  websiteTextFor,
} from './i18n/website.mjs';

function monthsFor(text) {
  return {
    jan: text('site.releases.monthjanuary'),
    feb: text('site.releases.monthfebruary'),
    mar: text('site.releases.monthmarch'),
    apr: text('site.releases.monthapril'),
    may: text('site.releases.monthmay'),
    jun: text('site.releases.monthjune'),
    jul: text('site.releases.monthjuly'),
    aug: text('site.releases.monthaugust'),
    sep: text('site.releases.monthseptember'),
    oct: text('site.releases.monthoctober'),
    nov: text('site.releases.monthnovember'),
    dec: text('site.releases.monthdecember'),
  };
}

export const STANDARD_PUBLICATION_URI = "at://did:plc:3xjxhc4iwdtw6mulvb35kfl3/site.standard.publication/3n4lwjea7sy2z";

const RAW_PAGE_TEMPLATE = `<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>{{pageTitle}}</title>
    <meta name="description" content="{{metaDescription}}">
    <meta property="og:title" content="{{ogTitle}}">
    <meta property="og:description" content="{{metaDescription}}">
    <meta property="og:url" content="{{ogUrl}}">
    <meta property="og:type" content="website">
    <meta property="og:image" content="https://solstone.app/static/share-card.png?v=d5755664ab">
    <meta property="og:image:width" content="1200">
    <meta property="og:image:height" content="630">
    <meta property="og:image:alt" content="solstone">
    <meta name="twitter:card" content="summary_large_image">
    <link rel="canonical" href="{{canonicalUrl}}">
    <link rel="site.standard.publication" href="${STANDARD_PUBLICATION_URI}">
    <link rel="icon" type="image/svg+xml" href="/static/mark.svg?v=83c74a4665">
    <link rel="apple-touch-icon" sizes="180x180" href="/apple-touch-icon.png">
    <meta name="color-scheme" content="light dark">
    <meta name="theme-color" content="#FEFCF8" media="(prefers-color-scheme: light)">
    <meta name="theme-color" content="#392E26" media="(prefers-color-scheme: dark)">
    <link rel="preload" href="/static/Comfortaa-Variable.woff2?v=8d0378a152" as="font" type="font/woff2" crossorigin>
    <link rel="preload" href="/static/inter-latin.woff2?v=33918eef2f" as="font" type="font/woff2" crossorigin>
    <link rel="preload" href="/static/inter-latin-bold.woff2?v=e03fb08473" as="font" type="font/woff2" crossorigin>
    <link rel="stylesheet" href="/static/tokens.css?v=cf6e8e4fad">
    <link rel="stylesheet" href="/static/tokens-dark.css?v=ee44a38d33">
    <link rel="stylesheet" href="/static/site.css?v=8962f4b071">
    <style>
        @media (max-width: 520px) { html:lang(de) #page-title { font-size: clamp(21px, 7vw, 30px); } }
    .page-intro, .stream-switch, .releases { min-width: 0; overflow-wrap: anywhere; hyphens: auto; }
        html:is(:lang(hi), :lang(mr)) :is(.page-intro, .stream-switch, .releases) { hyphens: manual; }
        .ss-pill { max-width: 100%; }
        #versions { margin-block: 0 22px; scroll-margin-top: 12rem; }
        #versions summary { cursor: pointer; padding-block: 12px; font-weight: 600; }
        #versions ul { display: flex; flex-wrap: wrap; gap: 6px; padding: 0; list-style: none; max-height: 42vh; overflow-y: auto; }
        #versions a { display: inline-block; padding: 9px; }
        .release .return { display: inline-block; margin-top: 10px; padding-block: 8px; font-size: 14px; }
        .page-intro .btn, .page-intro .store-badge { margin-top: 18px; }
        .stream-switch {
            display: flex; flex-wrap: wrap; gap: 6px; align-items: center;
            padding: 10px clamp(22px, 4vw, 44px);
        }
        @media (min-width: 1081px) {
            .stream-switch-wrap { position: sticky; top: 8px; z-index: 5; }
        }
        .ss-lead { font-size: 14px; color: var(--ink-soft); margin-right: 4px; }
        .ss-pill {
            display: inline-flex; align-items: center; min-height: 36px;
            font-size: 15px; font-weight: 500; line-height: 1;
            text-decoration: none; padding: 0 12px; border-radius: 999px;
            color: var(--ink); border: 1.5px solid transparent;
        }
        @media (max-width: 1080px), (pointer: coarse) {
            .ss-pill { min-height: 44px; }
        }
        a.ss-pill:hover { border-color: var(--hairline-2); }
        .ss-active { background: var(--ink); color: var(--cream); font-weight: 600; }
        .ss-home:not(.ss-active) { background: var(--orange-wash); }
        .releases .band-inner { max-width: calc(760px + 2 * clamp(22px, 4vw, 44px)); }
        .release { padding: 26px 0; border-top: 1px solid var(--hairline); }
        .release:first-of-type { border-top: none; padding-top: 0; }
        .release h2 { margin-bottom: 2px; scroll-margin-top: 124px; overflow-wrap: anywhere; }
        .release .rel-date { font-size: 15px; color: var(--ink-soft); margin-bottom: 14px; }
        .release h3.rel-section { font-size: 15px; font-weight: 600; color: var(--ink-soft); margin: 18px 0 6px; text-transform: lowercase; }
        .release p { margin: 8px 0; }
        .release ul { margin: 4px 0 8px; padding-left: 1.25rem; }
        .release li { margin-bottom: 8px; }
        .release li::marker { color: var(--ink-faint); }
        .release code { background: var(--cream-bright); padding: 1px 5px; border-radius: 4px; border: 0; }
        .rel-links { margin-top: 26px; padding-top: 14px; border-top: 1px solid var(--hairline); }
        @media (max-width: 640px) {
            .ss-lead { flex-basis: 100%; }
        }
    </style>
</head>
<body class="sun both">
    <div class="ground-sunrise" aria-hidden="true"></div>
    <div class="sunarc" id="sunarc" aria-hidden="true">
        <div class="sunarc-twilight"></div>
        <div class="sunarc-glow"></div>
        <div class="sunarc-sun"><svg viewBox="2.5 2.5 27 27" xmlns="http://www.w3.org/2000/svg" focusable="false"><path fill="#FFCC33" d="M16 2.5 Q17.057687783 5.007810543 18.589661566 7.257449068 A9.118033989 9.118033989 0 0 0 13.410338434 7.257449068 Q14.942312217 5.007810543 16 2.5 Z M23.935100906 5.078270576 Q23.316734245 7.728825204 23.233822722 10.449292599 A9.118033989 9.118033989 0 0 0 19.043662288 7.404962845 Q21.605359462 6.485438643 23.935100906 5.078270576 Z M28.83926297 11.828270576 Q26.781036911 13.609147511 25.114909466 15.761317696 A9.118033989 9.118033989 0 0 0 23.514410599 10.83548868 Q26.127349912 11.597305794 28.83926297 11.828270576 Z M28.83926297 20.171729424 Q26.127349912 20.402694206 23.514410599 21.16451132 A9.118033989 9.118033989 0 0 0 25.114909466 16.238682304 Q26.781036911 18.390852489 28.83926297 20.171729424 Z M23.935100906 26.921729424 Q21.605359462 25.514561357 19.043662288 24.595037155 A9.118033989 9.118033989 0 0 0 23.233822722 21.550707401 Q23.316734245 24.271174796 23.935100906 26.921729424 Z M16 29.5 Q14.942312217 26.992189457 13.410338434 24.742550932 A9.118033989 9.118033989 0 0 0 18.589661566 24.742550932 Q17.057687783 26.992189457 16 29.5 Z M8.064899094 26.921729424 Q8.683265755 24.271174796 8.766177278 21.550707401 A9.118033989 9.118033989 0 0 0 12.956337712 24.595037155 Q10.394640538 25.514561357 8.064899094 26.921729424 Z M3.16073703 20.171729424 Q5.218963089 18.390852489 6.885090534 16.238682304 A9.118033989 9.118033989 0 0 0 8.485589401 21.16451132 Q5.872650088 20.402694206 3.16073703 20.171729424 Z M3.16073703 11.828270576 Q5.872650088 11.597305794 8.485589401 10.83548868 A9.118033989 9.118033989 0 0 0 6.885090534 15.761317696 Q5.218963089 13.609147511 3.16073703 11.828270576 Z M8.064899094 5.078270576 Q10.394640538 6.485438643 12.956337712 7.404962845 A9.118033989 9.118033989 0 0 0 8.766177278 10.449292599 Q8.683265755 7.728825204 8.064899094 5.078270576 Z"/><circle cx="16" cy="16" r="6.5" fill="none" stroke="#E8913A" stroke-width="1.736067977"/></svg></div>
    </div>
    <div class="page">
        <a href="#main" class="skip-link">[[i18n:site.chrome.skiptocontent]]</a>
        <header class="site-header">
            <div class="bar">
                <a class="lockup" href="/"><img src="/static/lockup-solstone-horizontal.svg?v=4e45a9e870" alt="[[i18n:site.chrome.solstonehome]]" width="125" height="32"></a>
                <nav class="site-nav" aria-label="[[i18n:site.chrome.main]]">
                    <a href="/download">[[i18n:site.chrome.download]]</a>
                    <a href="/gallery">[[i18n:site.chrome.gallery]]</a>
                    <a href="/features">[[i18n:site.n404.features]]</a>
                    <a href="/tech">[[i18n:site.chrome.tech]]</a>
                    <a href="/blog/">[[i18n:site.chrome.blog]]</a>
                    <a href="https://github.com/solpbc">[[i18n:site.chrome.opensource]]</a>
                    <a href="https://support.solstone.app">[[i18n:site.chrome.support]]</a>
                    <a class="btn btn-primary btn-sm" href="/install">[[i18n:site.chrome.getstarted]]</a>
                </nav>
                <div class="header-actions">
                    <a class="btn btn-primary btn-sm" href="/install">[[i18n:site.chrome.getstarted]]</a>
                    <details class="site-menu">
                        <summary>[[i18n:site.chrome.menu]]</summary>
                        <nav aria-label="[[i18n:site.chrome.main]]">
                            <a href="/download">[[i18n:site.chrome.download]]</a>
                            <a href="/gallery">[[i18n:site.chrome.gallery]]</a>
                            <a href="/features">[[i18n:site.n404.features]]</a>
                            <a href="/tech">[[i18n:site.chrome.tech]]</a>
                            <a href="/blog/">[[i18n:site.chrome.blog]]</a>
                            <a href="https://github.com/solpbc">[[i18n:site.chrome.opensource]]</a>
                            <a href="https://support.solstone.app">[[i18n:site.chrome.support]]</a>
                        </nav>
                    </details>
                </div>
            </div>
        </header>
    <main id="main" tabindex="-1">
        <section class="band wrap" aria-labelledby="page-title">
            <div class="band-inner page-intro">
                <h1 id="page-title">{{heading}}</h1>
                <p class="lead">{{intro}}</p>
                {{primaryLink}}
            </div>
        </section>

        <div class="band wrap stream-switch-wrap">
        {{streamSwitcher}}
        </div>

        <section class="band wrap releases" aria-label="[[i18n:site.releasetemplate.releasehistory]]">
            <div class="band-inner">
            <!-- per-version <article> blocks here, newest first -->
            <nav class="links rel-links" aria-label="[[i18n:site.chrome.more]]">
                <a href="{{sourceUrl}}">[[i18n:site.chrome.sourcecodeongithub]]</a>
            </nav>
            </div>
        </section>
    </main>
        <footer class="site-footer">
            <div class="footer-row">
                <nav aria-label="[[i18n:site.chrome.footer]]">
                    <a href="/download">[[i18n:site.chrome.download]]</a>
                    <a href="/mobile">[[i18n:site.n404.mobile]]</a>
                    <a href="/gallery">[[i18n:site.chrome.gallery]]</a>
                    <a href="/features">[[i18n:site.n404.features]]</a>
                    <a href="/tech">[[i18n:site.chrome.tech]]</a>
                    <a href="/integrate">[[i18n:site.chrome.integrate]]</a>
                    <a href="https://services.solstone.app">[[i18n:site.chrome.services]]</a>
                    <a href="https://solpbc.org/privacy">[[i18n:site.chrome.privacy]]</a>
                    <a href="/releases">[[i18n:site.chrome.releases]]</a>
                    <a href="/blog/">[[i18n:site.chrome.blog]]</a>
                    <a href="https://trust.solstone.app">[[i18n:site.chrome.trust]]</a>
                    <a href="https://support.solstone.app">[[i18n:site.chrome.support]]</a>
                    <a href="/brand">[[i18n:site.n404.brand]]</a>
                    <a href="https://solpbc.org">sol pbc</a>
                </nav>
                <p class="fine">[[i18n:site.releasetemplate.n2026solpbcyourjournalisalways]]</p>
            </div>
        </footer>
    </div>
    <script src="/static/site.js?v=5503ce2444" defer></script>
    <script src="/static/sunarc.js?v=0366ca8ebc" defer></script>
</body>
</html>`;

const RELEASES_PLACEHOLDER = "            <!-- per-version <article> blocks here, newest first -->";

const STREAM_TO_KEY = {
  journal: "journal",
  macos: "macos",
  "journal-macos": "journalMacos",
  linux: "linux",
  windows: "windows",
  android: "android",
  wear: "wear",
  ios: "ios",
  browser: "browser",
  garmin: "garmin",
};

export function releasePageConfigsFor(locale = SOURCE_LOCALE, textFor = websiteTextFor) {
  const text = (id, values) => textFor(locale, id, values);
  const urlFor = (route) => canonicalUrlFor(route, locale);
  return {
    journal: {
      route: "/releases",
      pageTitle: text('site.releases.journalreleasessolstone'),
      ogTitle: text('site.releases.journalreleasessolstone'),
      metaDescription: text('site.releases.whatsnewinthejournalin'),
      ogUrl: urlFor("/releases"),
      canonicalUrl: urlFor("/releases"),
      stream: "journal",
      heading: text('site.releases.journalreleases'),
      intro: text('site.releases.whatsnewinthejournalnewest'),
      primaryLink: { href: "/install", text: text('site.chrome.getstarted') },
      sourceUrl: "https://github.com/solpbc/solstone-journal",
      unavailableUrl: "https://github.com/solpbc/solstone-journal/releases",
      unavailableLabel: text('site.releases.seejournalreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlejournal', { version }),
      linkifyBundledJournal: false,
    },
    macos: {
      route: "/releases/macos",
      pageTitle: text('site.releases.macappreleasessolstone'),
      ogTitle: text('site.releases.macappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstoneappfor'),
      ogUrl: urlFor("/releases/macos"),
      canonicalUrl: urlFor("/releases/macos"),
      stream: "macos",
      heading: text('site.releases.macappreleases'),
      intro: text('site.releases.thesearethemacappsown'),
      primaryLink: { href: "/download/macos", text: text('site.pagedownloadmacos.downloadthesolstoneappformac') },
      sourceUrl: "https://github.com/solpbc/solstone-macos",
      unavailableUrl: "https://github.com/solpbc/solstone-macos/releases",
      unavailableLabel: text('site.releases.seemacappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappformac', { version }),
      linkifyBundledJournal: true,
    },
    journalMacos: {
      route: "/releases/journal-macos",
      pageTitle: text('site.releases.journalappreleasessolstone'),
      ogTitle: text('site.releases.journalappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthejournalonmac'),
      ogUrl: urlFor("/releases/journal-macos"),
      canonicalUrl: urlFor("/releases/journal-macos"),
      stream: "journal-macos",
      heading: text('site.releases.journalappreleases'),
      intro: text('site.releases.thesearethejournalsownchanges'),
      primaryLink: { href: "/download/journal", text: text('site.pagedownloadjournal.downloadthejournalappformac') },
      sourceUrl: "https://github.com/solpbc/solstone-journal/tree/main/platforms/macos",
      unavailableUrl: "https://github.com/solpbc/solstone-journal/releases",
      unavailableLabel: text('site.releases.seejournalappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethejournalappformac', { version }),
      linkifyBundledJournal: true,
    },
    linux: {
      route: "/releases/linux",
      pageTitle: text('site.releases.linuxappreleasessolstone'),
      ogTitle: text('site.releases.linuxappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstonelinuxapp'),
      ogUrl: urlFor("/releases/linux"),
      canonicalUrl: urlFor("/releases/linux"),
      stream: "linux",
      heading: text('site.releases.linuxappreleases'),
      intro: text('site.releases.thesearethelinuxappsown'),
      primaryLink: { href: "/install#connect-linux", text: text('site.releases.installthesolstoneappforlinux') },
      sourceUrl: "https://github.com/solpbc/solstone-linux",
      unavailableUrl: "https://github.com/solpbc/solstone-linux/releases",
      unavailableLabel: text('site.releases.seelinuxappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforlinux', { version }),
      linkifyBundledJournal: true,
    },
    windows: {
      route: "/releases/windows",
      pageTitle: text('site.releases.windowsappreleasessolstone'),
      ogTitle: text('site.releases.windowsappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstonewindowsapp'),
      ogUrl: urlFor("/releases/windows"),
      canonicalUrl: urlFor("/releases/windows"),
      stream: "windows",
      heading: text('site.releases.windowsappreleases'),
      intro: text('site.releases.thesearethewindowsappsown'),
      primaryLink: { href: "/download/windows", text: text('site.pagedownloadwindows.downloadthesolstoneappforwindows') },
      sourceUrl: "https://github.com/solpbc/solstone-windows",
      unavailableUrl: "https://github.com/solpbc/solstone-windows/releases",
      unavailableLabel: text('site.releases.seewindowsappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforwindows', { version }),
      // The Windows client is a pairing client, not a journal host — its notes
      // never say "updated the bundled solstone journal to X", so keep linkify off.
      linkifyBundledJournal: false,
    },
    android: {
      route: "/releases/android",
      pageTitle: text('site.releases.androidappreleasessolstone'),
      ogTitle: text('site.releases.androidappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstoneandroidapp'),
      ogUrl: urlFor("/releases/android"),
      canonicalUrl: urlFor("/releases/android"),
      stream: "android",
      heading: text('site.releases.androidappreleases'),
      introHtml: text('site.releases.introandroid'),
      // Google Play is the first way in on Android, so the CTA is the store
      // listing. The signed APK on our own origin stays as the second way in, for
      // a phone without Google Play, and the intro links its download page.
      primaryLink: { href: "https://play.google.com/store/apps/details?id=app.solstone.observer.phone", text: text('site.pageinstall.getitongoogleplay'), badge: "google-play" },
      sourceUrl: "https://github.com/solpbc/solstone-android",
      unavailableUrl: "https://github.com/solpbc/solstone-android/releases",
      unavailableLabel: text('site.releases.seeandroidappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforandroid', { version }),
      // The Android app is a pairing client, not a journal host — keep linkify off.
      linkifyBundledJournal: false,
    },
    wear: {
      route: "/releases/wear",
      pageTitle: text('site.releases.wearosappreleasessolstone'),
      ogTitle: text('site.releases.wearosappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstoneappforx0be66cb8'),
      ogUrl: urlFor("/releases/wear"),
      canonicalUrl: urlFor("/releases/wear"),
      stream: "wear",
      heading: text('site.releases.wearosappreleases'),
      introHtml: text('site.releases.introwear'),
      primaryLink: { href: "/download/android#wear", text: text('site.releases.getthewatchapp') },
      sourceUrl: "https://github.com/solpbc/solstone-android",
      unavailableUrl: "https://github.com/solpbc/solstone-android/releases?q=wear-v",
      unavailableLabel: text('site.releases.seewearosappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforwearos', { version }),
      linkifyBundledJournal: false,
    },
    ios: {
      route: "/releases/ios",
      pageTitle: text('site.releases.iphoneappreleasessolstone'),
      ogTitle: text('site.releases.iphoneappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstoneappon'),
      ogUrl: urlFor("/releases/ios"),
      canonicalUrl: urlFor("/releases/ios"),
      stream: "ios",
      heading: text('site.releases.iphoneappreleases'),
      intro: text('site.releases.thesearetheiphoneappsown'),
      // The App Store is the one public way in on iPhone, so the CTA is the store
      // listing. TestFlight builds are tagged here too, which is why the intro says
      // the newest notes can run ahead of the store.
      primaryLink: { href: "https://apps.apple.com/app/id6776850664", text: text('site.pageinstall.downloadontheappstore'), badge: "app-store" },
      sourceUrl: "https://github.com/solpbc/solstone-swift",
      unavailableUrl: "https://github.com/solpbc/solstone-swift/releases",
      unavailableLabel: text('site.releases.seeiphoneappreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforiphone', { version }),
      // The iPhone app is a pairing client, not a journal host — keep linkify off.
      linkifyBundledJournal: false,
    },
    browser: {
      route: "/releases/browser",
      pageTitle: text('site.releases.browserextensionreleasessolstone'),
      ogTitle: text('site.releases.browserextensionreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstonebrowserextension'),
      ogUrl: urlFor("/releases/browser"),
      canonicalUrl: urlFor("/releases/browser"),
      stream: "browser",
      heading: text('site.releases.browserextensionreleases'),
      introHtml: text('site.releases.introbrowser'),
      primaryLink: null,
      sourceUrl: "https://github.com/solpbc/solstone-browser",
      unavailableUrl: "https://github.com/solpbc/solstone-browser/releases",
      unavailableLabel: text('site.releases.seebrowserextensionreleasesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneextension', { version }),
      linkifyBundledJournal: false,
    },
    garmin: {
      route: "/releases/garmin",
      pageTitle: text('site.releases.garminwatchappreleasessolstone'),
      ogTitle: text('site.releases.garminwatchappreleasessolstone'),
      metaDescription: text('site.releases.releasenotesforthesolstonegarminwatchapp'),
      ogUrl: urlFor("/releases/garmin"),
      canonicalUrl: urlFor("/releases/garmin"),
      stream: "garmin",
      heading: text('site.releases.garminwatchappreleases'),
      intro: text('site.releases.introgarmin'),
      primaryLink: {
        href: "https://apps.garmin.com/apps/460c00fe-ce74-44bc-b305-3ade8e474d57",
        text: text('site.releases.getitonconnectiq'),
      },
      sourceUrl: "https://github.com/solpbc/solstone-garmin",
      unavailableUrl: "https://github.com/solpbc/solstone-garmin/blob/main/CHANGELOG.md",
      unavailableLabel: text('site.releases.seegarminwatchappreleasenotesongithub'),
      articleTitle: (version) => text('site.releases.articlethesolstoneappforgarmin', { version }),
      linkifyBundledJournal: false,
    },
  };
}

export const RELEASE_PAGE_CONFIGS = releasePageConfigsFor(SOURCE_LOCALE);

export function releasePageConfig(key, locale = SOURCE_LOCALE, textFor = websiteTextFor) {
  const configs = releasePageConfigsFor(locale, textFor);
  return configs[key] ?? configs.journal;
}

export function parseAppcastItems(xml) {
  if (typeof xml !== "string") return [];

  const items = [];
  const itemRegex = /<item\b[^>]*>([\s\S]*?)<\/item>/g;

  for (const itemMatch of xml.matchAll(itemRegex)) {
    const itemXml = itemMatch[1];
    const versionMatch = itemXml.match(/<sparkle:shortVersionString>([\s\S]*?)<\/sparkle:shortVersionString>/);
    const pubDateMatch = itemXml.match(/<pubDate>([\s\S]*?)<\/pubDate>/);
    const descriptionMatch = itemXml.match(/<description\b[^>]*>([\s\S]*?)<\/description>/);
    const version = versionMatch?.[1]?.trim() ?? "";
    const pubDate = pubDateMatch?.[1]?.trim() ?? "";

    if (!version || !descriptionMatch || descriptionMatch[1] === "") continue;

    items.push({
      version,
      pubDate: pubDate || null,
      // An appcast <description> is XML text, so its entities are decoded here, once,
      // and only here: CHANGELOG.md, release bodies and NotesMarkdown are markdown,
      // where a code span keeps `&amp;` literal (Journal 2.0.75's notes).
      description: xmlUnescape(descriptionMatch[1]),
    });
  }

  return items;
}

const formatters = new Map();
function dateFormatter(locale) {
  if (!formatters.has(locale)) {
    formatters.set(locale, new Intl.DateTimeFormat(locale, { dateStyle: 'long', timeZone: 'UTC', numberingSystem: 'latn' }));
  }
  return formatters.get(locale);
}

export function formatReleaseDate(pubDate, locale = SOURCE_LOCALE, textFor = websiteTextFor) {
  if (!pubDate) return null;
  if (locale !== SOURCE_LOCALE) {
    const date = new Date(pubDate);
    if (Number.isNaN(date.getTime())) return null;
    return locale === 'my' ? formatBurmeseDate(date) : dateFormatter(locale).format(date);
  }
  const months = monthsFor((id, values) => textFor(locale, id, values));

  const match = String(pubDate).match(/(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})/);
  if (!match) return formatIsoReleaseDate(pubDate, months);

  const month = months[match[2].toLowerCase()];
  if (!month) return null;

  return `${month} ${Number(match[1])}, ${match[3]}`;
}

function formatIsoReleaseDate(pubDate, months) {
  const date = new Date(pubDate);
  if (Number.isNaN(date.getTime())) return null;

  const month = Object.values(months)[date.getUTCMonth()];
  if (!month) return null;

  return `${month} ${date.getUTCDate()}, ${date.getUTCFullYear()}`;
}

const CHANGELOG_VERSION_HEADING =
  /^##\s+\[?(\d+\.\d+(?:\.\d+)?(?:\s*\(\d+\))?)\]?(?:\s*(?:[-–—]\s*(\d{4}-\d{2}-\d{2})(?:\s+\([^)]*\))?|\(\s*(\d{4}-\d{2}-\d{2})(?:[^)]*)\)))?\s*$/;

function normalizeChangelogVersion(raw) {
  const match = String(raw).trim().match(/^(\d+\.\d+(?:\.\d+)?)\s*\((\d+)\)$/);
  return match ? `${match[1]}-${match[2]}` : String(raw).trim();
}

export function parseChangelogItems(text) {
  if (typeof text !== "string") return [];

  const items = [];
  let current = null;

  const flush = () => {
    if (!current) return;
    const description = current.body.join("\n").trim();
    if (current.version && description) {
      items.push({ version: current.version, pubDate: current.pubDate, description });
    }
    current = null;
  };

  for (const line of text.split(/\r?\n/)) {
    if (line.startsWith("## ")) {
      flush();
      const heading = line.match(CHANGELOG_VERSION_HEADING);
      if (heading) {
        current = {
          version: normalizeChangelogVersion(heading[1]),
          pubDate: heading[2] ?? heading[3] ?? null,
          body: [],
        };
      } else {
        current = null;
      }
      continue;
    }
    if (current) current.body.push(line);
  }
  flush();

  return items;
}

export function parseWinFeedItems(feed) {
  const assets = feed?.Assets;
  if (!Array.isArray(assets)) return [];

  const items = [];
  const seen = new Set();
  for (const asset of assets) {
    if (asset?.Type !== "Full") continue;
    const version = String(asset.Version ?? "").trim();
    if (!version || seen.has(version)) continue;
    const description = String(asset.NotesMarkdown ?? "").trim();
    if (!description) continue;
    seen.add(version);
    items.push({ version, pubDate: null, description });
  }

  return items;
}

export function renderNotesMarkdown(md, options = {}) {
  const source = String(md ?? "");
  const lines = source.split(/\r?\n/);
  const blocks = [];
  let listItems = [];

  const flushList = () => {
    if (!listItems.length) return;
    blocks.push(`<ul>\n${listItems.join("\n")}\n</ul>`);
    listItems = [];
  };

  for (const line of lines) {
    if (line.startsWith("### ")) {
      flushList();
      blocks.push(`<h3 class="rel-section">${renderInline(line.slice(4), options)}</h3>`);
    } else if (line.startsWith("- ")) {
      listItems.push(`<li>${renderInline(line.slice(2), options)}</li>`);
    } else if (/^\s{2,}\S/.test(line) && listItems.length) {
      const previous = listItems.pop();
      listItems.push(previous.replace("</li>", ` ${renderInline(line.trim(), options)}</li>`));
    } else if (line.trim() === "") {
      flushList();
    } else {
      flushList();
      blocks.push(`<p>${renderInline(line, options)}</p>`);
    }
  }

  flushList();
  return blocks.join("\n");
}

export function renderReleasesPage(items, config = "journal", options = {}) {
  const locale = options.locale ?? SOURCE_LOCALE;
  const explicit = Boolean(options.explicit);
  const packaged = options.packaged ?? PACKAGED_LOCALES;
  const textFor = options.textFor ?? websiteTextFor;
  const message = (id, values) => textFor(locale, id, values);

  let pageConfig;
  if (typeof config === "string") {
    pageConfig = releasePageConfig(config, locale, textFor);
  } else if (config && options.locale !== undefined && STREAM_TO_KEY[config.stream]) {
    pageConfig = releasePageConfig(STREAM_TO_KEY[config.stream], locale, textFor);
  } else {
    pageConfig = config ?? releasePageConfig("journal", locale, textFor);
  }

  const route = pageConfig.route ?? (pageConfig.stream === "journal" ? "/releases" : `/releases/${pageConfig.stream}`);
  const releasesHref = explicit ? localizedHref("/releases", websiteLocaleSlug(locale)) : "/releases";
  const seenIds = new Set();
  const jumps = [];
  const articles = items.map(item => {
    const anchorId = uniqueArticleId(item, seenIds);
    const suffix = anchorId.slice(('v' + item.version).length);
    jumps.push(`<li><a href="#${escapeHtml(anchorId)}">${escapeHtml(item.version + suffix)}</a></li>`);
    return renderArticle(item, pageConfig, { locale, textFor, releasesHref, anchorId, message });
  });
  const navigation = `<details id="versions"><summary>${message('site.releases.jump')}</summary><ul>${jumps.join('')}</ul></details>`;
  const channel = pageConfig.stream === 'wear' ? `<p>${message('site.releases.watchchannels')}</p>` : '';
  const sectionInner = items.length
    ? [channel, navigation, ...articles].join("\n")
    : renderUnavailableBody(pageConfig, message);
  const indentedSection = sectionInner
    .split("\n")
    .map((line) => `            ${line}`)
    .join("\n");

  const template = websiteTemplate(RAW_PAGE_TEMPLATE, message, locale);
  const filled = fillTemplate(template, pageConfig, locale, message);
  const finalized = finalizeWebsitePage(filled, {
    route,
    locale,
    explicit,
    indexable: true,
    packaged,
    message,
  });

  // Replacer is a function (not a string) so a `$`-sequence in the rendered
  // notes (e.g. a shell example like `$'…'`) is inserted literally and never
  // interpreted as a `String.replace` special pattern ($&, $', $`, $$).
  return finalized.replace(RELEASES_PLACEHOLDER, () => indentedSection);
}

function fillTemplate(template, config, locale, message) {
  const storeMarks = " " + message('site.releases.storemarks');
  return template
    .replaceAll("{{pageTitle}}", escapeHtml(config.pageTitle))
    .replaceAll("{{metaDescription}}", escapeHtml(config.metaDescription))
    .replaceAll("{{ogTitle}}", escapeHtml(config.ogTitle))
    .replaceAll("{{ogUrl}}", escapeHtml(config.ogUrl))
    .replaceAll("{{canonicalUrl}}", escapeHtml(config.canonicalUrl))
    .replaceAll("{{heading}}", escapeHtml(config.heading))
    .replaceAll("{{intro}}", renderIntro(config))
    .replaceAll("{{primaryLink}}", renderPrimaryLink(config.primaryLink))
    .replaceAll("{{storeMarks}}", config.primaryLink?.badge ? storeMarks : "")
    .replaceAll("{{streamSwitcher}}", streamSwitcher(config.stream, locale, message))
    .replaceAll("{{sourceUrl}}", escapeHtml(config.sourceUrl));
}

// Intro HTML carries a cataloged link in the complete sentence.
function renderIntro(config) {
  return config.introHtml ?? escapeHtml(config.intro);
}

// A store listing is linked with the store's own official badge, unaltered, so
// the text is the badge's alt text; the page then carries the stores' marks.
const STORE_BADGES = {
  "app-store": { src: "/static/badge-app-store.svg?v=a26fc5b383", width: 144 },
  "google-play": { src: "/static/badge-google-play.png?v=6e629c8fa7", width: 161 },
};

function renderPrimaryLink(link) {
  if (!link) return "";
  if (link.badge) {
    const badge = STORE_BADGES[link.badge];
    if (!badge) throw new Error(`unknown store badge: ${link.badge}`);
    return `<a href="${escapeHtml(link.href)}" class="store-badge intro-dl"><img src="${badge.src}" alt="${escapeHtml(link.text)}" width="${badge.width}" height="48"></a>`;
  }
  return `<a href="${escapeHtml(link.href)}" class="btn btn-primary btn-block-sm intro-dl">${escapeHtml(link.text)}</a>`;
}

function streamSwitcher(currentStream, locale, message) {
  const pill = (key, label, href, extraClass = "") => {
    const activeClass = key === currentStream ? " ss-active" : "";
    const suffixClass = extraClass ? " " + extraClass : "";
    const classes = "ss-pill" + activeClass + suffixClass;

    if (key === currentStream) {
      return '            <span class="' + classes + '" aria-current="page">' + label + "</span>";
    }

    return '            <a class="' + classes + '" href="' + href + '">' + label + "</a>";
  };

  return [
    websiteTemplate(`<nav class="stream-switch" aria-label="[[i18n:site.releasestreams.releasestreams]]">`, message, locale),
    websiteTemplate(`            <span class="ss-lead">[[i18n:site.releasestreams.releasenotesfor]]</span>`, message, locale),
    pill("journal", message('site.install.journal'), "/releases", "ss-home"),
    pill("macos", message('site.releasestreams.macapp'), "/releases/macos"),
    pill("journal-macos", message('site.install.journalapp'), "/releases/journal-macos"),
    pill("windows", message('site.releasestreams.windowsapp'), "/releases/windows"),
    pill("linux", message('site.releasestreams.linuxapp'), "/releases/linux"),
    pill("android", message('site.releasestreams.androidapp'), "/releases/android"),
    pill("wear", message('site.releasestreams.wearosapp'), "/releases/wear"),
    pill("ios", message('site.releasestreams.iphoneapp'), "/releases/ios"),
    pill("browser", message('site.releasestreams.browserextension'), "/releases/browser"),
    pill("garmin", message('site.releasestreams.garminwatchapp'), "/releases/garmin"),
    "</nav>",
  ].join("\n");
}

function renderUnavailableBody(config, message) {
  const link = `<a href="${escapeHtml(config.unavailableUrl)}">${escapeHtml(config.unavailableLabel)}</a>`;
  if (config.emptyBody) return `<p>${escapeHtml(config.emptyBody)} ${link}</p>`;
  return `<p>${message('site.releases.unavailable', { link })}</p>`;
}

function isoDateForAnchor(pubDate) {
  if (!pubDate) return null;
  const direct = String(pubDate).trim().match(/^(\d{4}-\d{2}-\d{2})/);
  if (direct) return direct[1];
  const date = new Date(pubDate);
  if (Number.isNaN(date.getTime())) return null;
  return date.toISOString().slice(0, 10);
}

function uniqueArticleId(item, seenIds) {
  const base = `v${String(item.version).replace(/[^A-Za-z0-9._-]+/g, "-")}`;
  if (!seenIds.has(base)) {
    seenIds.add(base);
    return base;
  }
  const iso = isoDateForAnchor(item.pubDate);
  if (iso) {
    const dated = `${base}-${iso}`;
    if (!seenIds.has(dated)) {
      seenIds.add(dated);
      return dated;
    }
  }
  let suffix = 2;
  while (seenIds.has(`${base}-${suffix}`)) suffix += 1;
  const candidate = `${base}-${suffix}`;
  seenIds.add(candidate);
  return candidate;
}

// Only show an editorial summary alongside its own upstream note. Versions
// can recur, even on a single day, and not every stream has a build number.
// Refresh the version, noteKey(renderNotesMarkdown(description)) and
// catalog id together after reviewing and translating a new summary.
// Check the complete visible note so a revised build cannot inherit copy
// based on a shared opening sentence. Ignore link destinations and layout.
function noteKey(notes) {
  const text = notes.replace(/<[^>]+>/g, "").replace(/\s+/g, " ").trim();
  let checksum = 2166136261;
  for (let i = 0; i < text.length; i++) {
    checksum = Math.imul(checksum ^ text.charCodeAt(i), 16777619);
  }
  return text.length + "-" + (checksum >>> 0).toString(16);
}

const summaries = {
  journal: ["2.0.121", "29209-95547eba", "memories"],
  macos: ["2.0.108", "99-c9df1fb3", "macname"],
  "journal-macos": ["2.0.121", "48-36b47beb", "bundled"],
  windows: ["2.0.84", "709-fb272177", "portuguese"],
  linux: ["2.0.81", "164-4f753d24", "retry"],
  android: ["2.1.81", "592-a142670a", "portuguese"],
  wear: ["1.0.7", "446-ac563192", "portuguese"],
  ios: ["2.0.46-202", "2248-4a13d30d", "restore"],
  browser: ["0.5.12", "2630-25ba1a31", "portuguese"],
  garmin: ["1.2.2", "174-b3a30b96", "short"],
};

function renderArticle(item, config, { locale, textFor, releasesHref, anchorId, message }) {
  const date = formatReleaseDate(item.pubDate, locale, textFor);
  const lines = [
    '<article class="release">',
    `    <h2 id="${escapeHtml(anchorId)}">${escapeHtml(config.articleTitle(item.version))}</h2>`,
  ];

  if (date) lines.push(`    <p class="rel-date">${date}</p>`);

  const notes = renderNotesMarkdown(item.description, {
    linkifyBundledJournal: config.linkifyBundledJournal,
    releasesHref,
  });
  if (notes) {
    if (locale !== SOURCE_LOCALE) {
      const summary = summaries[config.stream];
      if (summary && item.version === summary[0] && noteKey(notes) === summary[1]) {
        lines.push(`    <p class="rel-summary">${message('site.releases.' + summary[2])}</p>`);
      }
      lines.push(`    <p class="rel-language">${message('site.releases.english')}</p>`);
    }
    lines.push('    <div lang="en">');
    lines.push(
      notes
        .split("\n")
        .map((line) => `    ${line}`)
        .join("\n"),
    );
    lines.push('    </div>');
  }
  lines.push(`    <a class="return" href="#versions">↑ ${message('site.releases.back')}</a>`);
  lines.push("</article>");
  return lines.join("\n");
}

function xmlUnescape(text) {
  return String(text)
    .replaceAll("&lt;", "<")
    .replaceAll("&gt;", ">")
    .replaceAll("&quot;", '"')
    .replaceAll("&#39;", "'")
    .replaceAll("&apos;", "'")
    .replaceAll("&amp;", "&");
}

function escapeHtml(text) {
  return String(text)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function renderInline(text, options = {}) {
  const codeSpans = [];
  const escaped = escapeHtml(text);
  const withCodePlaceholders = escaped.replace(/`([^`]*?)`/g, (_, code) => {
    const index = codeSpans.length;
    codeSpans.push(`<code>${code}</code>`);
    return `\x00C${index}\x00`;
  });

  const withLinks = withCodePlaceholders.replace(/\[([^\]]*?)\]\(([^)]*?)\)/g, (match, linkText, url) => {
    if (!/^https?:\/\//i.test(url)) return match;
    return `<a href="${url}">${linkText}</a>`;
  });

  const releasesHref = options.releasesHref || "/releases";
  const withBundledJournal = options.linkifyBundledJournal
    ? withLinks.replace(
        /\b(updated the bundled solstone journal to )(\d+\.\d+\.\d+)\b/gi,
        (_match, prefix, version) => `${prefix}<a href="${releasesHref}#v${version}">${version}</a>`,
      )
    : withLinks;

  const withBold = withBundledJournal.replace(/\*\*([\s\S]+?)\*\*/g, "<strong>$1</strong>");
  return withBold.replace(/\x00C(\d+)\x00/g, (_, index) => codeSpans[Number(index)]);
}
