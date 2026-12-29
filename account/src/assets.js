export const PORTAL_CSS_HREF = '/portal.css?v=27';
export const SUNARC_JS_SRC = '/sunarc.js?v=4';

export const PORTAL_CSS = `/* services.solstone.app — the account portal's own tokens.
   Derived from the design-system palette under the names this portal uses
   (--sunarc-arc-angle, --sunarc-twilight-minutes, tile cream). The root
   marketing tokens are a different surface; this file does not mirror them.
   Appearance follows prefers-color-scheme only. There is no in-app switch.
   Normal-size orange text uses --orange-text-aa. --orange-ink stays for large
   text (.hero-tag), the beat icons, and the focus border.
   Primary buttons are --ink-on-brand on --orange (7.08:1).
   The light day ground is --sunarc-ground-light-day. --cream is paint. */

@font-face {
  font-family: "Comfortaa";
  src: url("/fonts/comfortaa-latin.woff2?v=2") format("woff2");
  font-weight: 700; font-display: swap;
}
@font-face {
  font-family: "Inter";
  src: url("/fonts/inter-latin.woff2?v=2") format("woff2");
  font-weight: 400; font-display: swap;
}
@font-face {
  font-family: "Inter";
  src: url("/fonts/inter-latin-bold.woff2?v=2") format("woff2");
  font-weight: 600 700; font-display: swap;
}

:root {
  color-scheme: light dark;
  --cream:        #FCF3E4;  /* page bg (surface.cream) */
  --cream-bright: #FEFCF8;  /* elevated card / input bg (surface.cream.bright) */
  --paper:        #FFFFFF;  /* grouped-list rows */
  --ink:          #1A1A1A;  /* primary text (surface.dark as text color) */
  --ink-soft:     #5B5246;  /* secondary warm grey-brown */
  --ink-faint:    #6E6453;  /* meta — darkened to clear WCAG AA 4.5:1 on cream/paper */
  --hairline:     #ECE3D0;  /* warm divider/border */
  --hairline-2:   #E2D7BF;  /* stronger warm border */
  --orange:       #E8913A;  /* sol.orange — DECORATION ONLY (no text on it unless dark-ink) */
  --orange-ink:   #B06A1A;  /* large text, beat icons, and the focus border */
  --orange-wash:  #FBEFDD;  /* soft orange tint for on-pills / accents */
  --danger:       #9F2D2D;  /* destructive text (5.9:1 on light) */
  --focus:        #B06A1A;
  --orange-text-aa: #A15F17; /* normal-size orange text; 4.58:1 on --cream, 4.92:1 on --cream-bright, 5.04:1 on --paper */
  --ink-on-brand: #1A1A1A; /* text on --orange (7.08:1) and --gold (11.55:1); same in both appearances */
  --panel: rgb(254 252 248 / 0.95); /* content sheet; 95% cream-bright preserves night contrast */
  --danger-wash: #F8E9E6; /* .error fill and the danger hovers; the token SOT value */
  --error-ink: #7d2525; /* 8.22:1 on --danger-wash */
  --success: #3F9D6A;
  --success-ink: #166534;
  --success-wash: #E7F1E9;
  --warn: #C99A2E;
  --warn-ink: #7C4A0C;
  --warn-wash: #FBF1D6;
  --gold: #FFCC33;
  /* type — Comfortaa and Inter are self-hosted above */
  --font-display: "Comfortaa", ui-rounded, "Trebuchet MS", system-ui, sans-serif;
  --font-body:    "Inter", system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  --font-mono:    ui-monospace, "SF Mono", Menlo, monospace;
  --radius:       14px;
  --radius-sm:    9px;
  /* tag tokens — pending CMO palette ratification */
  --tag-builtin-ink: #8A5314; /* 5.56:1 on --orange-wash */
  --tag-free-bg:     #EDEFEA;
  --tag-free-ink:    #4F5848; /* 6.43:1 on --tag-free-bg */
  --tag-neutral-bg:  #F0ECE2; /* --ink-faint is 4.93:1 */
  --hover-fill: #FBF6EC; /* menu and secondary hover; --ink is 16.16:1 */
  --row-hover: #FDFBF6; /* --ink is 16.83:1 */
  --orange-hover: #E9963F; /* primary hover; --ink-on-brand is 7.38:1 */
  --danger-line: #E2C4C4; /* decorative; 1.38:1 on --danger-wash */
  --mark-faint: #C9BFA8; /* decorative chevron and empty icon; 1.66:1 on --cream */
  --pill-dot: #C2B89F; /* decorative; 1.67:1 on --tag-neutral-bg */
  --track-off: #D8CFBC; /* decorative off track; 1.51:1 on --cream-bright */
  --knob: #FFFFFF; /* decorative; dark is the specified #FCF3E4, not --paper and not light --ink */
  --shadow-menu: rgba(60, 45, 25, 0.16); /* decorative */
  --shadow-raise: rgba(90, 70, 40, 0.04); /* decorative */
  --shadow-knob: rgba(0, 0, 0, 0.25); /* decorative */
  /* sun-arc time-of-day background — locked 2026-09-19, amended 2026-09-23 (the day in
     both appearances). The appearance is the owner's prefers-color-scheme, never the
     clock. The light day ground is --sunarc-ground-light-day (this page's tile cream).
     --cream is portal paint and flips with the appearance, so the engine does not read
     it. Light night, true dark, and the whole dark row are the spec's table. */
  --sunarc-ground-light-day: #FCF3E4;
  --sunarc-arc-angle: 36deg;
  --sunarc-bow-ratio: 0.07919;
  --sunarc-diameter-ratio: 1.6180339887;
  --sunarc-overshoot: 1;
  --sunarc-envelope-edge: 0.22;
  --sunarc-peak-opacity: 0.55;
  --sunarc-peak-opacity-dark: 0.20;
  --sunarc-twilight-minutes: 30;
  --sunarc-ground-light-night: #AEA393;
  --sunarc-ground-light-deep: #8C806E;
  --sunarc-ground-dark-day: #392E26;
  --sunarc-ground-dark-night: #2E241C;
  --sunarc-ground-dark-deep: #281E17;
  --sunarc-glow-color: #FFCC33;
  --sunarc-glow-radius-ratio: 1.6180339887;
  --sunarc-glow-day-alpha: 0.22;
  --sunarc-glow-mid-stop: 38%;
  --sunarc-glow-mid-ratio: 0.45;
  --sunarc-twilight-radius-ratio: 2.6180339887;
  --sunarc-twilight-alpha-dark: 0.62;
  --sunarc-twilight-alpha-light: 0.95;
  --sunarc-twilight-sink: 0.10;
  --sunarc-true-dark-min: 180;
  --sunarc-sunrise: #FFF3CF;
}

* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body {
  margin: 0;
  min-height: 100vh;
  background: var(--sunarc-mixed, var(--cream));
  color: var(--ink);
  font-family: var(--font-body);
  font-size: 16px;
  line-height: 1.55;
  -webkit-font-smoothing: antialiased;
}
main {
  position: relative;
  z-index: 1;
  width: 100%;
  max-width: 600px;
  margin: 0 auto;
  padding: 40px 20px 72px;
}
/* The content sheet is --panel over the sun arc in either appearance.
   Light is 90% cream-bright. Dark is 90% of the dark cream. */
main {
  background: var(--panel);
  border-radius: var(--radius);
}
@media (prefers-color-scheme: dark) {
  :root {
    --cream: #221C19;
    --cream-bright: #2B231C;
    --paper: #332820;
    --panel: rgb(34 28 25 / 0.90);
    --ink: #FCF3E4;
    --ink-soft: #D0C6B8;
    --ink-faint: #B0A699;
    --hairline: #484038;
    --hairline-2: #514840;
    --orange-text-aa: #F2A451;
    --orange-ink: #F2A451;
    --focus: #F2A451;
    --orange-wash: #493524;
    --danger: #D7998C;
    --danger-wash: #3F271F;
    --error-ink: #DFAB9D; /* 6.87:1 on --danger-wash; OKLab mix of --danger and --ink at 0.2 */
    --success-ink: #7AB58B;
    --success-wash: #333729;
    --warn-ink: #CEA245;
    --warn-wash: #443622;
    --tag-builtin-ink: #F5B472; /* 6.41:1 on --orange-wash; OKLab mix of --orange-text-aa and --ink at 0.2 */
    --tag-free-bg: #2A2820; /* 9.65:1 with --tag-free-ink; OKLab mix of --cream and --success-wash at 0.45 */
    --tag-free-ink: #C2D7BB; /* 9.65:1 on --tag-free-bg; OKLab mix of --ink and --success-ink at 0.45 */
    --tag-neutral-bg: #3B3129; /* --ink-faint is 5.29:1; OKLab mix of --paper and --hairline at 0.4 */
    --hover-fill: #3C2D22; /* --ink is 12.00:1; OKLab mix of --paper and --orange-wash at 0.4 */
    --row-hover: #3D332B; /* --ink is 11.18:1; OKLab mix of --paper and --hairline-2 at 0.35 */
    --orange-hover: #EC9A3A; /* --ink-on-brand is 7.67:1; OKLab mix of --orange and --gold at 0.15 */
    --danger-line: #93665B; /* decorative; 2.82:1 on --danger-wash; OKLab mix of --danger and --danger-wash at 0.42 */
    --mark-faint: #7E756A; /* decorative; 3.17:1 on --paper; OKLab mix of --ink-faint and --hairline at 0.46 */
    --pill-dot: #8E8579; /* decorative; 3.49:1 on --tag-neutral-bg; OKLab mix of --ink-faint and --hairline-2 at 0.34 */
    --track-off: #4C443C; /* decorative; 1.50:1 on --paper; OKLab mix of --hairline and --hairline-2 at 0.5 */
    --knob: #FCF3E4; /* decorative; the specified dark ink, so the knob stays light */
    --shadow-menu: rgba(28, 26, 26, 0.16); /* decorative; OKLab mix of --ink-on-brand and --cream at 0.22 */
    --shadow-raise: rgba(29, 27, 26, 0.04); /* decorative; OKLab mix of --ink-on-brand and --cream at 0.38 */
    --shadow-knob: rgba(27, 26, 26, 0.25); /* decorative; OKLab mix of --ink-on-brand and --cream at 0.12 */
  }
  body { background: var(--sunarc-mixed, var(--sunarc-ground-dark-day)); }
}

.sunarc { position: fixed; inset: 0; z-index: 0; pointer-events: none; overflow: hidden; }
.sunarc-twilight, .sunarc-glow, .sunarc-sun { position: absolute; pointer-events: none; }
.sunarc .mark { width: 100%; height: 100%; display: block; }

/* ---- type ---- */
/* headings are AUTHORED in the lowercase house style — never force-lowercased
   in CSS, so authored casing stays intact across every owner-facing surface. */
h1 {
  font-family: var(--font-display);
  font-weight: 700;
  font-size: 1.6rem;
  letter-spacing: -0.01em;
  margin: 0 0 4px;
  line-height: 1.2;
}
h2 {
  font-family: var(--font-body);
  font-weight: 600;
  font-size: 1.02rem;
  margin: 0 0 6px;
  color: var(--ink);
}
p { margin: 0 0 14px; color: var(--ink-soft); }
a { color: var(--orange-text-aa); text-decoration: underline; text-decoration-thickness: 1px; text-underline-offset: 0.18em; }
a:hover { text-decoration-thickness: 2px; }
.meta { color: var(--ink-faint); font-size: 0.88rem; margin: 0 0 4px; }
.section-label {
  font-size: 0.74rem; letter-spacing: 0.06em;
  color: var(--ink-faint); margin: 26px 2px 8px; font-weight: 600;
}
.lead { color: var(--ink-soft); margin: 0 0 22px; }
hr { border: 0; border-top: 1px solid var(--hairline); margin: 18px 0; }

/* ---- brand header (flow / pre-auth pages) ---- */
.brandbar { display: flex; align-items: center; gap: 9px; margin-bottom: 28px; }
.brandbar .mark { width: 26px; height: 26px; flex: none; }
.brandbar .wordmark {
  font-family: var(--font-display); font-weight: 700;
  font-size: 1.22rem; color: var(--ink); letter-spacing: 0.01em;
}

/* ---- site chrome: persistent top bar + top-right sign-in menu ---- */
/* The conventional app shell for a single-column portal: brand-home on the
   left, a sign-in target on the right (the owner's initial) that opens a
   dropdown holding home / manage sign-in / sign out. We deliberately avoid the
   noun "account" anywhere owner-visible OR in our own framing — this is the
   owner's sign-in to manage their services (services brand canon § "the
   account relationship — internal only"; operator direction 2026-06-11). */
.topbar {
  display: flex; align-items: center; justify-content: space-between;
  gap: 12px; padding-bottom: 14px; margin-bottom: 22px;
  border-bottom: 1px solid var(--hairline);
}
.topbar .home { display: flex; align-items: center; gap: 9px; text-decoration: none; }
.topbar .home:hover { text-decoration: none; }
.topbar .home .mark { width: 24px; height: 24px; flex: none; }
.topbar .home .wordmark {
  font-family: var(--font-display); font-weight: 700;
  font-size: 1.12rem; color: var(--ink); letter-spacing: 0.01em;
}
.usermenu { position: relative; }
.usermenu > summary {
  list-style: none; cursor: pointer; display: flex; align-items: center; gap: 7px;
  padding: 4px 8px 4px 4px; border-radius: 999px; border: 1px solid var(--hairline);
  background: var(--cream-bright); min-height: 44px;
}
.usermenu > summary::-webkit-details-marker { display: none; }
.usermenu > summary:hover { border-color: var(--hairline-2); }
.usermenu > summary:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
.avatar {
  width: 32px; height: 32px; border-radius: 50%; flex: none;
  background: var(--orange-wash); color: var(--tag-builtin-ink);
  display: flex; align-items: center; justify-content: center;
  font-weight: 700; font-size: 0.95rem; font-family: var(--font-display);
}
.usermenu .caret { width: 11px; height: 7px; color: var(--ink-faint); }
.usermenu[open] > summary { border-color: var(--hairline-2); background: var(--paper); }
.menu {
  position: absolute; right: 0; top: calc(100% + 8px); z-index: 20;
  width: 264px; max-width: calc(100vw - 32px);
  background: var(--paper); border: 1px solid var(--hairline-2); border-radius: var(--radius);
  box-shadow: 0 8px 28px var(--shadow-menu); padding: 6px; overflow: hidden;
}
.menu .head { padding: 10px 12px 12px; border-bottom: 1px solid var(--hairline); margin-bottom: 6px; }
.menu .head .lbl { font-size: 0.74rem; color: var(--ink-faint); letter-spacing: 0.04em; }
.menu .head .who { font-weight: 600; color: var(--ink); font-size: 0.95rem; word-break: break-all; }
.menu .head .seen { font-size: 0.82rem; color: var(--ink-faint); margin-top: 2px; }
.menu a, .menu button.mi {
  display: flex; align-items: center; justify-content: space-between; gap: 8px; width: 100%;
  padding: 11px 12px; border-radius: var(--radius-sm); text-decoration: none;
  color: var(--ink); font: inherit; font-size: 0.95rem; background: none; border: 0;
  cursor: pointer; text-align: left; min-height: 44px;
}
.menu a:hover, .menu button.mi:hover { background: var(--hover-fill); text-decoration: none; }
.menu .ext { color: var(--ink-faint); width: 12px; height: 12px; }
.menu .sep { height: 1px; background: var(--hairline); margin: 6px 4px; }
.menu .signout { color: var(--danger); }
.menu .signout:hover { background: var(--danger-wash); }
.pagehead { margin-bottom: 18px; }
.signed-in { color: var(--ink-faint); font-size: 0.9rem; margin: 0; }
.signed-in strong { color: var(--ink-soft); font-weight: 600; }

/* ---- optionality intro prose ---- */
.intro { max-width: 60ch; margin: 6px 0 28px; color: var(--ink-soft); font-size: 1.02rem; line-height: 1.6; }
.intro strong { color: var(--ink); font-weight: 600; }

/* ---- grouped list (iCloud-pane register) ---- */
.group {
  background: var(--paper);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  overflow: hidden;
  box-shadow: 0 1px 2px var(--shadow-raise);
}
.group + .group { margin-top: 14px; }

/* a service / settings row */
.row {
  display: flex; align-items: center; gap: 14px;
  padding: 16px 18px;
  text-decoration: none; color: inherit;
  min-height: 64px;
}
.row + .row { border-top: 1px solid var(--hairline); }
a.row:hover { background: var(--row-hover); text-decoration: none; }
.row .ic { width: 30px; height: 30px; flex: none; color: var(--ink-soft); }
.row .body { flex: 1 1 auto; min-width: 0; overflow-wrap: anywhere; }
.row.request-link { color: var(--ink); text-decoration: none; min-height: 44px; }
.row.request-link:focus-visible { outline-offset: -3px; }
.topbar > a, .back, .footer > a, .terms-links a { display: inline-flex; min-height: 44px; align-items: center; }
[data-key-info] { overflow-wrap: anywhere; }
.error a, .error a:hover, .error a:focus { color: var(--ink); text-decoration: underline; }
.page-jump { position: fixed; z-index: 100; inset: 8px auto auto 8px; padding: 12px; color: var(--ink); background: var(--paper); }
.page-jump:not(:focus) { transform: translateY(-160%); }
.terms-links summary { cursor: pointer; padding: 12px 0; font-weight: 600; }
.terms-links a { display: flex; }
.terms-links { margin: 12px 0; }
form[data-support-form] input[type=file] { display: block; width: 100%; min-height: 44px; margin-bottom: 16px; font: inherit; }
form[data-support-form] ::file-selector-button { min-height: 44px; max-width: 100%; white-space: normal; margin-right: 10px; background: var(--cream-bright); color: var(--ink); border: 1px solid var(--hairline-2); border-radius: var(--radius-sm); padding: 8px 12px; font: inherit; }
.row .title { font-weight: 600; color: var(--ink); font-size: 1rem; }
.row .desc { color: var(--ink-faint); font-size: 0.875rem; line-height: 1.4; margin-top: 1px; }
.row .trail { flex: none; display: flex; align-items: center; gap: 10px; }
.row .chevron { width: 8px; height: 14px; color: var(--mark-faint); flex: none; }
/* when a row's buttons leave too little room for its text, the buttons go below it, and wrap if they still don't fit. */
.row:has(.trail form) { flex-wrap: wrap; }
.row:has(.trail form) .body { flex-basis: 11rem; }
.row:has(.trail form) .trail { flex: 0 1 auto; flex-wrap: wrap; justify-content: flex-end; max-width: 100%; margin-left: auto; }
/* a plan's price never breaks inside the number: when its button leaves no room, the button goes below. */
.row:has(.trail [name=plan]) { flex-wrap: wrap; }
.row:has(.trail [name=plan]) .body { flex-basis: min-content; min-width: min-content; overflow-wrap: normal; }
.row:has(.trail [name=plan]) .trail { max-width: 100%; margin-left: auto; }
/* external-destination row: a quiet ↗ after the title, signalling the link
   leaves this portal (e.g. the scout page's "what's new" → solstone.app). */
.row .title .ext { width: 11px; height: 11px; color: var(--ink-faint); margin-left: 3px; vertical-align: -1px; }

/* status pill */
.pill {
  display: inline-flex; align-items: center; gap: 6px;
  font-size: 0.8rem; font-weight: 600; padding: 3px 10px; border-radius: 999px;
  white-space: nowrap;
}
.pill.on  { background: var(--orange-wash); color: var(--tag-builtin-ink); }
.pill.off { background: var(--tag-neutral-bg); color: var(--ink-faint); }
.pill .dot { width: 7px; height: 7px; border-radius: 50%; }
.pill.on .dot  { background: var(--orange); }
.pill.off .dot { background: var(--pill-dot); }

/* catalog + service-page components (services-sitemap revamp, part 1) */
.price { font-family:var(--font-body); font-weight:600; font-size:.92rem; color:var(--ink); white-space:nowrap; }
.price .per { color:var(--ink-faint); font-weight:400; }
.tag { display:inline-flex; align-items:center; font-size:.74rem; font-weight:600; letter-spacing:.02em; padding:3px 9px; border-radius:999px; white-space:nowrap; }
.tag.builtin { background:var(--orange-wash); color:var(--tag-builtin-ink); }      /* was #8A5314 */
.tag.free { background:var(--tag-free-bg); color:var(--tag-free-ink); }             /* was #EDEFEA / #4F5848 */
.tag.soon { background:var(--tag-neutral-bg); color:var(--ink-faint); }            /* was #F0ECE2 */
.brandlock { display:flex; align-items:center; gap:8px; color:var(--orange-text-aa); font-size:.95rem; margin:0 0 18px; }
.brandlock .dot { width:7px; height:7px; border-radius:50%; background:var(--orange); flex:none; }
.hero-tag { font-family:var(--font-display); font-weight:700; font-size:1.18rem; color:var(--orange-ink); margin:2px 0 14px; }
.beat { display:flex; align-items:flex-start; gap:13px; padding:16px 0; border-top:1px solid var(--hairline); }
.beat:first-child { border-top:0; }
.beat > svg { flex:none; width:22px; height:22px; color:var(--orange-ink); }
.beat .bt { font-weight:600; color:var(--ink); margin:0 0 3px; }
.beat .bd { color:var(--ink-soft); font-size:.92rem; line-height:1.5; margin:0; }
.beat .bi { flex:none; color:var(--orange-ink); margin-top:1px; }
.pricecard { display:flex; align-items:center; justify-content:space-between; gap:16px; flex-wrap:wrap; }
.pricecard .big { font-family:var(--font-display); font-weight:700; font-size:1.5rem; color:var(--ink); }
.pricecard .alt { color:var(--ink-faint); font-size:.9rem; margin-top:2px; }
.statusline { display:flex; align-items:center; gap:10px; flex-wrap:wrap; color:var(--ink-soft); font-size:.95rem; }
.statusline .k { color:var(--ink-faint); }
.free-note { color:var(--ink-faint); font-size:.86rem; }

/* a real toggle (for services that can be turned OFF from the web) */
.switch { position: relative; width: 46px; height: 28px; flex: none; }
.switch input { position: absolute; opacity: 0; width: 100%; height: 100%; margin: 0; cursor: pointer; }
.switch .track {
  position: absolute; inset: 0; border-radius: 999px;
  background: var(--track-off); transition: background .15s;
}
.switch .knob {
  position: absolute; top: 3px; left: 3px; width: 22px; height: 22px; border-radius: 50%;
  background: var(--knob); box-shadow: 0 1px 2px var(--shadow-knob); transition: transform .15s;
}
.switch input:checked + .track { background: var(--orange); }
.switch input:checked + .track + .knob { transform: translateX(18px); }
.switch input:focus-visible + .track { outline: 2px solid var(--focus); outline-offset: 2px; }

/* ---- buttons ---- */
.btn, button.btn {
  display: inline-flex; align-items: center; justify-content: center; gap: 8px;
  min-height: 46px; padding: 11px 18px; border-radius: var(--radius-sm);
  font: inherit; font-weight: 600; cursor: pointer; border: 1px solid transparent;
  text-decoration: none;
}
.btn.primary  { background: var(--orange); color: var(--ink-on-brand); border-color: var(--orange); }
.btn.primary:hover { background: var(--orange-hover); filter: brightness(1.02); }
.btn.secondary { background: transparent; color: var(--ink); border-color: var(--hairline-2); }
.btn.secondary:hover { background: var(--hover-fill); text-decoration: none; }
.btn.danger { background: transparent; color: var(--danger); border-color: var(--danger-line); }
.btn.danger:hover { background: var(--danger-wash); text-decoration: none; }
.btn.block { width: 100%; }
.btn[disabled] { opacity: .55; cursor: not-allowed; }
.btn-row { display: flex; gap: 10px; flex-wrap: wrap; margin-top: 4px; }

/* ---- forms ---- */
label { display: block; font-size: 0.9rem; color: var(--ink-soft); margin-bottom: 6px; }
input[type=email], input[type=text], input.code, textarea, select {
  width: 100%; min-height: 46px; padding: 12px 13px;
  border: 1px solid var(--hairline-2); border-radius: var(--radius-sm);
  background: var(--cream-bright); font: inherit; color: var(--ink); margin-bottom: 14px;
}
input:focus, textarea:focus, select:focus { outline: 2px solid var(--focus); outline-offset: 1px; border-color: var(--orange-ink); }
button:focus-visible, a:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
/* acknowledgement row — a real, touch-sized consent target */
.ack { display: flex; align-items: center; gap: 10px; min-height: 46px; margin-bottom: 14px; color: var(--ink); cursor: pointer; }
.ack input[type=checkbox] { flex: none; width: 20px; height: 20px; margin: 0; accent-color: var(--orange); }
.ack input[type=checkbox]:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
input.code {
  font-family: var(--font-mono); font-size: 1.5rem;
  letter-spacing: 8px; text-align: center;
}
.cf-turnstile { min-height: 65px; margin: 2px 0 16px; display: flex; align-items: center;
  justify-content: center; border: 1px dashed var(--hairline-2); border-radius: var(--radius-sm);
  color: var(--ink-faint); font-size: 0.85rem; }

/* ---- notices / states ---- */
.notice {
  background: var(--orange-wash); border-left: 3px solid var(--orange);
  border-radius: var(--radius-sm); padding: 12px 14px; margin: 0 0 16px;
  color: var(--ink-soft); font-size: 0.92rem;
}
.notice:empty { background: transparent; border: 0; padding: 0; margin: 0; }
.terms-box { border: 2px solid var(--ink); border-radius: var(--radius-sm); padding: 14px 16px; margin: 18px 0 24px; color: var(--ink); }

/* ---- legal prose (/terms) ---- */
main.terms > .back:has(+ .lang-picker) { margin-bottom: 8px; }
main.terms > .lang-picker { margin: 0 0 18px; }
main.terms .meta { margin: 6px 0 18px; }
main.terms hr { margin: 32px 0; }
main.terms hr + h2 { margin-top: 0; }
main.terms hr + .meta { margin: 0; }
main.terms h2 {
  font-family: var(--font-body);
  font-weight: 700;
  font-size: 1.25rem;
  line-height: 1.3;
  letter-spacing: -0.01em;
  margin: 32px 0 10px;
  color: var(--ink);
}
main.terms h3 {
  font-family: var(--font-body);
  font-weight: 600;
  font-size: 1.05rem;
  line-height: 1.35;
  margin: 26px 0 8px;
  color: var(--ink);
}
main.terms h2 + h3 { margin-top: 14px; }

/* Burmese stacks marks above and below the letters: at the usual heading height,
   a wrapped heading's lines touch. */
html:lang(my) :is(h1, h2, h3) { line-height: 1.65; }

/* Vietnamese stacks two marks on a letter: set tighter than this, a wrapped
   heading's lines can touch. */
html:lang(vi) :is(h1, h2, h3) { line-height: 1.3; }

/* Korean is written with spaces, so a line ends at one and never inside a word.
   Only a run too long for its line breaks. */
html:lang(ko) { word-break: keep-all; overflow-wrap: break-word; }
main.terms ul { margin: 0 0 16px; padding-left: 1.35rem; color: var(--ink-soft); }
main.terms li { margin: 0 0 10px; color: var(--ink-soft); }
main.terms li:last-child { margin-bottom: 0; }
main.terms p strong, main.terms li strong { color: var(--ink); font-weight: 600; }
main.terms code { font-family: var(--font-mono); font-size: 0.9em; color: var(--ink); }
.error {
  background: var(--danger-wash); border-left: 3px solid var(--danger);
  border-radius: var(--radius-sm); padding: 12px 14px; margin: 0 0 16px;
  color: var(--error-ink); font-size: 0.92rem;
}
.pay-price { font-size: 1.02rem; color: var(--ink); margin: 0 0 16px; }
.pay-price strong { font-size: 1.25rem; }
.card.pay { margin-top: 16px; }
.card.pay .ack { margin: 18px 0; }
.card.pay .btn.block + .btn.block { margin-top: 10px; }
.card.pay > .disclosure { margin: 14px 0 0; }
.plans { border: 0; margin: 0; padding: 0; display: grid; gap: 8px; }
.plans legend { font-weight: 600; color: var(--ink); padding: 0; margin-bottom: 8px; }
.plans label { display: flex; align-items: center; gap: 10px; min-height: 48px; margin: 0; padding: 0 14px; border: 1px solid var(--hairline-2); border-radius: var(--radius-sm); font-size: 1rem; color: var(--ink); cursor: pointer; }
.plans label:has(input:checked) { border-color: var(--orange-ink); background: var(--orange-wash); }
.plans input { flex: none; width: 20px; height: 20px; margin: 0; accent-color: var(--orange); }
.plans input:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
.facts h2 { font-size: 1.02rem; margin: 0 0 8px; }
.plans ~ .facts h2 { margin-top: 18px; }
.facts ul { list-style: none; margin: 0; padding: 0; }
.facts li { padding: 9px 0; border-top: 1px solid var(--hairline); font-size: .93rem; color: var(--ink-soft); }
.facts li strong { color: var(--ink); }
/* Only the chosen plan's facts show. A browser that can't do this shows both plans, each under its name. */
@supports selector(:has(*)) {
  .plans ~ .facts hr, .plans ~ .facts [data-key-info-plan] > p { display: none; }
  .card.pay:has(#plan-annual:checked) [data-key-info-plan=monthly], .card.pay:has(#plan-monthly:checked) [data-key-info-plan=annual] { display: none; }
}
.sign-in-first { margin: -6px 0 16px; font-size: .93rem; color: var(--ink-soft); }
.sign-in-first a { display: inline-block; padding: 11px 0; }
[data-purchase-email] .email, [data-paid-return] .email { overflow-wrap: anywhere; }
[data-purchase-email] .btn { margin-top: 14px; }
.under-btn { margin: 10px 0 16px; font-size: .93rem; color: var(--ink-soft); }
.disclosure { color: var(--ink-faint); font-size: 0.86rem; margin-top: 22px; }

/* empty state: icon + heading + desc + action */
.empty { text-align: center; padding: 30px 18px; color: var(--ink-faint); }
.empty .ic { width: 38px; height: 38px; margin: 0 auto 12px; color: var(--mark-faint); display: block; }
.empty h2 { color: var(--ink-soft); }
.empty p { color: var(--ink-faint); margin: 0 auto 16px; max-width: 36ch; }

/* card (single panel, e.g. consent) */
.card {
  background: var(--paper); border: 1px solid var(--hairline);
  border-radius: var(--radius); padding: 22px; box-shadow: 0 1px 2px var(--shadow-raise);
}
.card + .card { margin-top: 16px; }

/* grant blocks (consent) */
.grant { display: flex; gap: 14px; padding: 14px 0; }
.grant + .grant { border-top: 1px solid var(--hairline); }
.grant .n {
  flex: none; width: 26px; height: 26px; border-radius: 50%;
  background: var(--orange-wash); color: var(--tag-builtin-ink);
  display: flex; align-items: center; justify-content: center;
  font-weight: 700; font-size: 0.9rem;
}
.grant .gt { font-weight: 600; color: var(--ink); margin-bottom: 2px; }
.grant .gd { color: var(--ink-soft); font-size: 0.93rem; }
.grant .gb { flex: 1; min-width: 0; }

/* an expander inside a card: native <details>, opens in place. Ink, a caret that turns and no
   underline, so it never reads as a link that leaves the page. */
.fold > summary {
  list-style: none; cursor: pointer; display: block; min-height: 44px; padding: 11px 18px 11px 0;
  line-height: 1.5; color: var(--ink); font-size: 0.9rem; font-weight: 600;
}
.fold > summary::-webkit-details-marker { display: none; }
.fold > summary::after {
  content: ""; display: inline-block; width: 7px; height: 7px;
  margin: 0 -18px 0 10px; vertical-align: 2px; /* takes no width, so it never wraps alone */
  border-right: 1.75px solid var(--ink-soft); border-bottom: 1.75px solid var(--ink-soft);
  transform: translateY(-2px) rotate(45deg); transition: transform 120ms ease;
}
.fold[open] > summary::after { transform: translateY(2px) rotate(-135deg); }
.fold > summary:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; border-radius: var(--radius-sm); }
.fold[open] { padding-bottom: 6px; }
@media (prefers-reduced-motion: reduce) {
  .fold > summary::after { transition: none; }
}

/* standard footer — the quiet trust/transparency links live here, not in the menu */
.footer {
  margin-top: 36px; padding-top: 18px; border-top: 1px solid var(--hairline);
  display: flex; flex-wrap: wrap; gap: 8px 20px; align-items: center;
}
.footer a { color: var(--ink-faint); font-size: 0.86rem; display: inline-flex; align-items: center; gap: 5px; }
.footer a:hover { color: var(--orange-text-aa); }
.footer .ext { width: 11px; height: 11px; }

/* nav (sub-pages) */
.subnav { display: flex; gap: 16px; flex-wrap: wrap; margin: 0 2px 18px; }
.subnav a { color: var(--ink-soft); font-size: 0.9rem; text-decoration: none; }
.subnav a:hover { text-decoration: underline; }
.back { display: inline-flex; align-items: center; gap: 6px; color: var(--ink-soft);
  font-size: 0.9rem; margin: 0 0 14px; text-decoration: none; }
.back:hover { text-decoration: underline; }

/* spinner / waiting */
.waiting { display: flex; align-items: center; gap: 12px; color: var(--ink-soft); }
.spinner {
  width: 20px; height: 20px; border-radius: 50%; flex: none;
  border: 3px solid var(--hairline-2); border-top-color: var(--orange);
  animation: spin 0.8s linear infinite;
}
@keyframes spin { to { transform: rotate(360deg); } }

@media (max-width: 420px) {
  main { padding: 28px 16px 60px; }
  h1 { font-size: 1.42rem; }
  main.terms h2 { font-size: 1.15rem; }
  .row { padding: 14px 15px; }
  .btn-row .btn { flex: 1 1 auto; }
}

/* ---- per-backup erasure controls and receipts ---- */
.mono { font-family: var(--font-mono); font-size: 0.9em; overflow-wrap: anywhere; }
.pill.erasing { background: var(--warn-wash); color: var(--warn-ink); }
.pill.erasing .dot { background: var(--warn); }
.pill.erased { background: var(--success-wash); color: var(--success-ink); }
.pill.erased .dot { background: var(--success); }

.row-action {
  display: inline-flex; align-items: center; justify-content: center;
  min-height: 44px; padding: 8px 14px; border-radius: var(--radius-sm);
  font: inherit; font-size: 0.9rem; font-weight: 600; text-decoration: none;
  cursor: pointer; border: 1px solid var(--danger-line); background: transparent;
  color: var(--danger); white-space: nowrap;
}
.row-action:hover { background: var(--danger-wash); text-decoration: none; }
.row-action.neutral { border-color: var(--hairline-2); color: var(--ink); }
.row-action.neutral:hover { background: var(--hover-fill); }

.erase-details { margin: 12px 0 16px; border-top: 1px solid var(--hairline); padding-top: 8px; }
.erase-details > summary {
  cursor: pointer; color: var(--orange-text-aa); font-size: 0.9rem; font-weight: 600;
  min-height: 44px; display: flex; align-items: center; gap: 6px; list-style: none;
}
.erase-details > summary::-webkit-details-marker { display: none; }
.erase-details > summary::before {
  content: '+'; display: inline-flex; align-items: center; justify-content: center;
  width: 20px; height: 20px; border-radius: 50%; background: var(--orange-wash);
  color: var(--tag-builtin-ink); font-size: 0.85rem; font-weight: 700; flex: none;
}
.erase-details[open] > summary::before { content: '-'; }
.erase-details > summary:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; border-radius: var(--radius-sm); }
.erase-details > p { margin: 4px 0 8px 26px; font-size: 0.9rem; color: var(--ink-soft); }

.method-block {
  min-width: 0; overflow-wrap: anywhere;
  border: 1px solid var(--hairline); border-radius: var(--radius-sm);
  background: var(--cream-bright); padding: 16px; margin-bottom: 14px;
}
.method-block .btn { max-width: 100%; white-space: normal; overflow-wrap: anywhere; }
.method-block h3 { margin: 0 0 4px; font-size: 0.98rem; font-weight: 600; color: var(--ink); }
.method-block > p { font-size: 0.9rem; margin: 0 0 12px; }

.key-input {
  font-family: var(--font-mono); font-size: 0.95rem; letter-spacing: 0.04em;
  line-height: 1.5; resize: vertical; min-height: 76px;
}
.key-progress { font-size: 0.84rem; color: var(--ink-faint); margin: -8px 0 12px; }
.key-progress.valid { color: var(--success-ink); font-weight: 600; }

.meta-dl { margin: 14px 0 16px; border-top: 1px solid var(--hairline); }
.meta-dl-row {
  display: flex; justify-content: space-between; align-items: baseline; gap: 12px;
  padding: 10px 0; border-bottom: 1px solid var(--hairline); font-size: 0.92rem;
}
.meta-dl-row dt { color: var(--ink-faint); }
.meta-dl-row dd { margin: 0; color: var(--ink); font-weight: 600; text-align: right; }

.option-list { display: flex; flex-direction: column; gap: 12px; margin: 14px 0 18px; }
.option-item {
  border: 1px solid var(--hairline); border-radius: var(--radius-sm);
  background: var(--cream-bright); padding: 14px 16px;
}
.option-item h3 { margin: 0 0 4px; font-size: 0.95rem; font-weight: 600; color: var(--ink); }
.option-item p { margin: 0; font-size: 0.9rem; color: var(--ink-soft); }

@media (max-width: 520px) {
  [data-service-list] .row, .row.backup-row {
    display: grid; grid-template-columns: 30px minmax(0, 1fr);
    column-gap: 14px; row-gap: 10px; align-items: start;
  }
  [data-service-list] .row .trail, .row.backup-row .trail { grid-column: 2; justify-content: flex-start; flex-wrap: wrap; }

  [data-service-list] .row .trail { justify-content: space-between; }
  .meta-dl-row { flex-direction: column; gap: 2px; }
  .meta-dl-row dd { text-align: left; }
}

.row[data-reclaim-row] { display: grid; grid-template-columns: 30px minmax(0, 1fr); }
.row[data-reclaim-row] .trail { grid-column: 1 / -1; min-width: 0; }
.row [data-reclaim-access] { width: 100%; min-width: 0; white-space: normal; overflow-wrap: anywhere; }
/* Closing a sign-in: what happens to each encrypted backup. Getting a kept one back. */
.closure-backups { margin: 20px 0; }
.closure-backups .card { padding-top: 4px; padding-bottom: 4px; }
.reclaim-steps { margin: 24px 0; }
.reclaim-steps ol { padding-left: 1.3rem; margin: 12px 0; }
.reclaim-steps li { margin: 0 0 12px; }
.reclaim-steps li > p { margin: 0 0 6px; }
.reclaim-cmd {
  display: flex; gap: 10px; align-items: flex-start;
  background: var(--hover-fill); border: 1px solid var(--hairline); border-radius: var(--radius-sm);
  padding: 10px 12px;
}
.reclaim-cmd code {
  flex: 1; min-width: 0; font-family: var(--font-mono); font-size: 0.85rem;
  white-space: pre-wrap; overflow-wrap: anywhere; color: var(--ink);
}
.reclaim-cmd .btn { flex: none; min-height: 44px; }
.nobr { white-space: nowrap; }

/* screen-reader-only utility */
.sr-only {
  position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px;
  overflow: hidden; clip: rect(0, 0, 0, 0); white-space: nowrap; border: 0;
}

/* footer language picker — native zero-JS <details> inline disclosure */
.lang-picker { flex: 1 0 100%; margin-top: 6px; font-family: var(--font-body); }
.lang-picker > summary {
  list-style: none; cursor: pointer;
  display: inline-flex; align-items: center; gap: 7px;
  min-height: 44px; padding: 0 12px;
  background: var(--cream-bright); color: var(--ink);
  border: 1px solid var(--hairline-2); border-radius: var(--radius-sm);
  font-size: 0.86rem; font-weight: 500; line-height: 1.2;
  white-space: nowrap; text-transform: none;
}
.lang-picker > summary::-webkit-details-marker { display: none; }
.lang-picker-globe { width: 15px; height: 15px; flex: none; color: var(--ink-soft); }
.lang-picker > summary::after {
  content: ""; width: 6px; height: 6px; flex: none; margin-inline-start: 1px;
  border-right: 1.5px solid var(--ink-soft); border-bottom: 1.5px solid var(--ink-soft);
  transform: translateY(-1.5px) rotate(45deg); transition: transform 120ms ease;
}
.lang-picker[open] > summary::after { transform: translateY(1.5px) rotate(-135deg); }
.lang-picker > summary:hover { border-color: var(--ink-faint); }
.lang-picker > summary:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; }
.lang-picker:not([open]) > nav { display: none; }
.lang-picker nav {
  display: block; width: fit-content; max-width: 100%;
  margin-top: 8px; padding: 6px;
  background: var(--paper); border: 1px solid var(--hairline-2);
  border-radius: var(--radius-sm);
}
.lang-picker ul {
  list-style: none; margin: 0; padding: 0;
  display: flex; flex-wrap: wrap; gap: 2px 4px;
}
.lang-picker li { margin: 0; padding: 0; }
.lang-picker li.lang-picker-reset {
  flex: 1 0 100%; display: flex;
  border-bottom: 1px solid var(--hairline);
  margin-bottom: 4px; padding-bottom: 4px;
}
.lang-picker a {
  display: inline-flex; align-items: center;
  min-height: 44px; padding: 0 11px;
  color: var(--ink); font-size: 0.86rem; line-height: 1.3;
  text-decoration: none; white-space: nowrap; text-transform: none;
  border-radius: 6px;
}
.lang-picker a:hover { background: var(--hover-fill); color: var(--ink); text-decoration: none; }
.lang-picker a:focus-visible { outline: 2px solid var(--focus); outline-offset: -2px; }
.lang-picker a[aria-current] { background: var(--orange-wash); color: var(--ink); font-weight: 600; }
.lang-picker li.lang-picker-reset a { color: var(--ink-soft); }
@media (max-width: 420px) {
  .lang-picker a { white-space: normal; }
}
@media (prefers-reduced-motion: reduce) {
  .lang-picker > summary::after { transition: none; }
}
@media print {
  .lang-picker { display: none; }
}
`;

export const FONT_FILES = {
  'comfortaa-latin.woff2': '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',
  'inter-latin-bold.woff2': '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',
  'inter-latin.woff2': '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',
};

export function fontBytes(name) {
  const encoded = FONT_FILES[name];
  if (!encoded) return undefined;
  return Uint8Array.from(atob(encoded), (c) => c.charCodeAt(0));
}
