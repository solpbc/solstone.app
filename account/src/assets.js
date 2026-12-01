export const PORTAL_CSS_HREF = '/portal.css?v=16';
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
  src: url("/fonts/comfortaa-latin.woff2") format("woff2");
  font-weight: 700; font-display: swap;
}
@font-face {
  font-family: "Inter";
  src: url("/fonts/inter-latin.woff2") format("woff2");
  font-weight: 400 700; font-display: swap;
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
.row .body { flex: 1 1 auto; min-width: 0; }
.row .title { font-weight: 600; color: var(--ink); font-size: 1rem; }
.row .desc { color: var(--ink-faint); font-size: 0.875rem; line-height: 1.4; margin-top: 1px; }
.row .trail { flex: none; display: flex; align-items: center; gap: 10px; }
.row .chevron { width: 8px; height: 14px; color: var(--mark-faint); flex: none; }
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
.terms-box { border: 2px solid var(--ink); border-radius: var(--radius-sm); padding: 12px 14px; margin: 0 0 16px; }
.error {
  background: var(--danger-wash); border-left: 3px solid var(--danger);
  border-radius: var(--radius-sm); padding: 12px 14px; margin: 0 0 16px;
  color: var(--error-ink); font-size: 0.92rem;
}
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
.erase-details > summary:focus-visible { outline: 2px solid var(--focus); outline-offset: 2px; border-radius: 6px; }
.erase-details > p { margin: 4px 0 8px 26px; font-size: 0.9rem; color: var(--ink-soft); }

.method-block {
  border: 1px solid var(--hairline); border-radius: var(--radius-sm);
  background: var(--cream-bright); padding: 16px; margin-bottom: 14px;
}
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
  .row.backup-row {
    display: grid; grid-template-columns: 30px minmax(0, 1fr);
    column-gap: 14px; row-gap: 10px; align-items: start;
  }
  .row.backup-row .trail { grid-column: 2; justify-content: flex-start; flex-wrap: wrap; }
  .meta-dl-row { flex-direction: column; gap: 2px; }
  .meta-dl-row dd { text-align: left; }
}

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
`;

export const FONT_FILES = {
  'comfortaa-latin.woff2': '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',
  'inter-latin.woff2': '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',
};

export function fontBytes(name) {
  const encoded = FONT_FILES[name];
  if (!encoded) return undefined;
  return Uint8Array.from(atob(encoded), (c) => c.charCodeAt(0));
}
