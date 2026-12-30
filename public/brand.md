# solstone brand

the solstone logo, lockups, status logos, app icons, colors, brand system, voice and design tokens in one plain-text file.

- human page: https://solstone.app/brand
- complete brand kit (.zip): https://solstone.app/brand/assets/solstone.zip
- how the logo is built (10-plate geometry): https://solstone.app/brand/logo
- dayground (time-of-day background spec + engine): https://solstone.app/brand/dayground.md
- stickers (print masters + shop notes): https://solstone.app/brand/stickers

this site loads nothing from anyone else's server: no third-party fonts, no analytics, no tracking, no cookies. copy any assets or CSS files you use into your own project; never hotlink them from solstone.app.

## 1. the logo

the solstone logo is ten inward-bowed beams around an open ring (`viewBox="2.5 2.5 27 27"`, ring `r=6.5`, stroke `1.736067977`, tip radius `13.5`). nothing is set inside the ring. one geometry is used at every size.

- full color (light grounds): `https://solstone.app/brand/assets/solstone/svg/mark.svg`
- white (dark grounds): `https://solstone.app/brand/assets/solstone/svg/mark-white.svg`
- single-color ink (`#1A1A1A`): `https://solstone.app/brand/assets/solstone/svg/mark-black.svg`
- stacked lockup (`solstone.app`, full color): `https://solstone.app/brand/assets/solstone/svg/lockup-solstone-app.svg`
- stacked lockup (white): `https://solstone.app/brand/assets/solstone/svg/lockup-solstone-app-white.svg`
- horizontal lockup (`solstone`, full color): `https://solstone.app/brand/assets/solstone/svg/lockup-solstone-horizontal.svg`
- horizontal lockup (white): `https://solstone.app/brand/assets/solstone/svg/lockup-solstone-horizontal-white.svg`

matching PNG ladders (`16`, `32`, `64`, `128`, `256`, `512`, `1024`) live at `/brand/assets/solstone/png/<name>-<size>.png` and vector PDFs at `/brand/assets/solstone/pdf/<name>.pdf`.

- **minimum sizes:** 32 px for the plain logo, 22 px for the status family, 16 px SVG only for favicons.
- **rendering rule:** always render from SVG at the target pixel size; never downsample a large PNG.
- **clear space:** one ring radius (6.5 units, about 0.4815x tip radius) beyond the tip circle on screen; 8% of displayed size floor for status logos below 32 px in platform chrome; ~3 mm starting guide on physical objects.
- **don't:** put anything inside the open ring, recolor the logo, stretch, rotate, add shadows/gradients/glows, trap it in a box, or capitalize `solstone`.

## 2. status logos & semantic chips

six status logos, and no seventh. every one answers one question: *is your journal receiving what you share right now?* offline is the honest floor (never show healthy unless confirmed). minimum size: 22 px.

| state | meaning | file |
|---|---|---|
| healthy | yes, receiving | `/brand/assets/solstone/svg/mark.svg` |
| connecting | about to know (50% ring arc, 1.0 s/rev linear; static under reduced motion) | `/brand/assets/solstone/svg/mark-connecting-animated.svg` and `mark-connecting.svg` |
| attention | yes, but something needs you | `/brand/assets/solstone/svg/mark-attention.svg` |
| paused | no, paused or not set up (held dash) | `/brand/assets/solstone/svg/mark-paused.svg` |
| offline | no, unintentional (bolt between two 110° fragments) | `/brand/assets/solstone/svg/mark-offline.svg` |
| error | no, something is broken (faceted X) | `/brand/assets/solstone/svg/mark-error.svg` |

**semantic status chips (warm-only, no cool blue):**
- healthy / done: `--success #3F9D6A` (decoration), `--success-ink #166534` on `--success-wash #E7F1E9` (light); `#7AB58B` on `#333729` (dark)
- caution / pending: `--warn #C99A2E` (decoration), `--warn-ink #7C4A0C` on `--warn-wash #FBF1D6` (light); `#CEA245` on `#443622` (dark)
- error / destructive: `--danger #9F2D2D` on `--danger-wash #F8E9E6` (light); `#D7998C` on `#3F271F` (dark)
- needs your action: `--orange-wash #FBEFDD` with `#1A1A1A` text (light); `#493524` with `#F2A451` text (dark)
- waiting / neutral: neutral chip (`--ink-soft` on `--cream-bright`, hairline border) or hollow outline on timelines; never a color.

## 3. app icons & QR

- squircle (`#FCF3E4` @ 97%, transparent corners; slides & docs): `/brand/assets/solstone/svg/app-icon-cream-squircle.svg`
- light square (`#FCF3E4` @ 97%; ios, macos, watchos and Google Play full-bleed source; wear os uses the same `#FCF3E4` ground with a 66/108 adaptive foreground): `/brand/assets/solstone/svg/app-icon-cream.svg`
- dark square (`#221C19` @ 97%; OS dark mode on ios, macos and android): `/brand/assets/solstone/svg/app-icon-dark.svg`
- transparent (100% edge-to-edge open center; windows, linux, extensions, favicons, Garmin): `/brand/assets/solstone/svg/app-icon-transparent.svg`
- journal app icon (separate ring-free owner mark; generic `your · journal` waiting tile on `#FCF3E4`): `/brand/assets/solstone/svg/journal-app-icon-cream-squircle.svg`
- QR code (encodes `https://solstone.app`, scan-verified, minimum 2 cm / 0.8 in): `/brand/assets/solstone/qr/qr-solstone-app.svg`, `qr-cream-1024.png`, `qr-white-1024.png`

## 4. colors & dark appearance

### identity, grounds & inks (light)

| token | hex | use |
|---|---|---|
| `--gold` | `#FFCC33` | logo beams; decoration only |
| `--orange` | `#E8913A` | logo ring, flat primary button fill (`#1A1A1A` text = 7.08:1); decoration only, never text |
| `--orange-text-aa` | `#A15F17` | normal-size orange text and links on light (5.04 white / 4.92 surface cream / 4.58 tile cream) |
| `--orange-ink` | `#B06A1A` | focus rings, non-text UI, large text on light (4.27 / 4.16 / 3.88; clears 3:1, not 4.5:1) |
| `--orange-wash` | `#FBEFDD` | soft warm wash; pair with `#1A1A1A` text on light (`#A15F17` is 4.44:1 here) |
| `--cream` (tile cream) | `#FCF3E4` | icon and QR-tile ground |
| `--cream-bright` (surface cream) | `#FEFCF8` | page / web-surface ground; never an icon ground |
| `--paper` | `#FFFFFF` | paper grounds and raised cards |
| `--surface-dark` / `--ink` | `#1A1A1A` | primary text on light, full dark graphic ground |
| `--tone-1` / `--tone-2` | `#EFE4CF` / `#E4D6BC` | deboss and tonal textures from tile cream |
| `--ink-soft` / `--ink-faint` | `#5B5246` / `#6E6453` | secondary / meta text on warm grounds |
| `--ink-soft-paper` / `--ink-faint-paper` | `#555555` / `#767676` | secondary / meta text on pure white paper |
| `--hairline` / `--hairline-2` | `#ECE3D0` / `#E2D7BF` | warm dividers and borders |

brass is a material for hardware and engraving only, never an ink. the brand palette's only exception is the dayground aurora (`#6CF0A8` to `#A27CFF`) in true dark (UI status colors and dark mode derive beside it).

### dark appearance (`prefers-color-scheme: dark`)

surfaces follow the owner's system setting, never the clock. containers step lighter with elevation: `--cream #221C19` -> `--cream-bright #2B231C` -> `--paper #332820`.

- text: `--ink #FCF3E4` (13.0:1+ on paper), `--ink-soft #D0C6B8` (8.4:1+), `--ink-faint #B0A699` (5.9:1+)
- lines: `--hairline #484038`, `--hairline-2 #514840`
- orange text & focus: `--orange-text-aa` / `--orange-ink` / `--focus` = `#F2A451` (6.96:1 on `#332820`, 7.50:1 on `#2B231C`, 8.18:1 on `#221C19`); `--orange-wash #493524`
- fixed button ink: `--ink-on-brand #1A1A1A` on flat `--orange #E8913A` (7.08:1 in both modes)
- danger fill label: `--ink-on-danger #FFFFFF` light (7.27:1) / `#1A1A1A` dark on `#D7998C` (7.31:1)

## 5. brand system

- **seven radii:** `5.632`, `6.5`, `7.368`, `9.118`, `13.5`, `13.5 * phi`, `13.5 * phi^2` (`phi = 1.6180339887`).
- **five directions (logo & field):** `18°`, `54°`, `90°`, `126°`, `162°`; angles are `36°` or its halves (`18°`, `9°`, `4.5°`).
- **one line weight:** hairline = ring stroke / 10 (1 px floor on screen; ink at 30% on cream, cream at 28% on ink, or full gold).
- **one object rule:** a ground, one logo, at most one graphic (the solar instrument, the field at construction dose, or the cropped time-of-day sun) and at most one built accent, in at most two colors.
- **typography:** Comfortaa Bold for display, Inter for text (both open source, self-hosted, never from a CDN). lowercase everywhere; seven named styles (`eyebrow` 13 px bold after 18x2 orange rule, `display`, `heading` 28 px, `lede` 19 px, `body` 17 px web / 16 px app, `text action` 16 px bold underlined, `meta` 13.5 px). hard floor: 12 px.

## 6. voice & words

- **home headline:** `the journal you've always wanted, kept for you.` (`always local · 100% open source · only yours`)
- **agent tagline:** `a memory your agents can work from. on your device, owned by you.`
- **one sentence:** `ambient automatic memory so you can be fully present.`
- **press boilerplate:** sol pbc is a Colorado public benefit corporation building open-source, privacy-respecting tools for digital self-determination: letting individuals directly collect and gain insight from their personal data. the company's flagship product is solstone, an open-source, local-first personal journal platform. the solstone app takes in what you share with it, and all of it goes into your journal, a memory the AI agents you use can work from, always private, only yours. binding covenants in article 8 of sol pbc's articles of incorporation lock its privacy commitments: any successor must assume covenants no less protective, and your data is never sold. the covenants can't be amended without the founder's personal signature, and after him, the language can only get stronger, never weaker. founded by jeremie miller (creator of XMPP/Jabber) in 2026.

**four rules:**
1. lowercase everywhere (except formal legal documents, third-party names, places and standard acronyms); `solstone`, `sol pbc` and `vit` are always lowercase.
2. owners, not users (in product and press copy, say `customer` only for paid service relationships; formal legal documents use the broader defined term from sol pbc's articles of incorporation; never claim an owner count).
3. two parts: **the solstone app** (installed on a device; takes in what you share with it) and **your journal** (holds everything, always private, only yours). land the journal in the same breath whenever stating what the app takes in.
4. no surveillance verbs (never write watch, monitor, track or record for what the solstone app does).

## 7. design tokens & stylesheets

copy these files into what you build; never hotlink them from solstone.app:

- light tokens + Comfortaa `@font-face`: https://solstone.app/static/tokens.css
- dark appearance companion: https://solstone.app/static/tokens-dark.css
- dayground engine + test table: https://solstone.app/brand/dayground/dayground.js and https://solstone.app/brand/dayground/dayground.json

```text
brand system (logo, palette, spacing)
    |
    v  one-way derivation
design tokens (tokens.css + tokens-dark.css on web)
    |
    v  copied into each web surface (never hotlinked)
solstone.app · web views · owner tiles
```

## 8. terms

free to use for press, writing about solstone, integrations and showing a project works with solstone. no account, no form, no permission email. don't modify the logos, imply sol pbc endorsement, or use them as your own product or social identity. questions: https://solpbc.org/contact

## 9. foundations & surface tiers

- **name origin:** derived from the medieval sunstone (Icelandic: sólarsteinn), used to locate the sun on overcast days.
- **four principles:** structural trust; restraint in layout (separate opaque paper panels, flat fills, no frosted glass or nested card stacks); daylight and warm dark (system appearance, never clock-flipped); calm at rest (built for owners rather than engagement: no info blue, no dark patterns).
- **four surface tiers:**
  - tier 1 (brand-forward): `solstone.app`, `solpbc.org`: full voice, Comfortaa display + Inter body, warm cream or paper white.
  - tier 2 (product chrome): journal dashboard, `services.solstone.app`: full voice at onboarding and entry views, small quiet lockup in working chrome; per-facet accent allowed in journal views.
  - tier 3 (sibling brands): `v-it.org`, `rook.host`, `thermals.cloud`: own logo or wordmark, palette and type; shares lowercase voice and restraint.
  - tier 4 (utility & portals): `support.solstone.app`, `status.solstone.app`, `trust.solstone.app`: plain structure, shared token core, accessible orange text only.

## 10. typography, layout, spacing & components

- **font stacks:**
  - `--font-display`: `'Comfortaa', ui-rounded, 'Trebuchet MS', system-ui, sans-serif` (700; display titles and lockups only)
  - `--font-body`: `'Inter', system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif` (400/600/700; 17 px web, 16 px app, 12 px hard floor)
  - `--font-mono`: `ui-monospace, 'SF Mono', Menlo, monospace`
- **multilingual rules:** Burmese headings use `line-height: 1.65`; Korean roots set `word-break: keep-all; overflow-wrap: break-word`; lowercase is authored, never forced via `text-transform`.
- **spacing scale (`--space-1`..`--space-8`):** `4, 8, 14, 18, 22, 28, 36, 48 px`.
- **breakpoints & widths:** mobile `375 px` (test `390 x 844`), tablet `768 px`, desktop `1280 px`; content track `1120 px`, reading column `640 px`.
- **targets:** `44 px` touch minimum (`46 px` primary mobile controls); `24 px` pointer-only minimum.
- **radii & squircle:** `18 px` section panels, `14 px` (`--radius`) cards/groups/menus, `9 px` (`--radius-sm`) buttons/inputs, continuous squircle `0.225 x side` with `0.6` smoothing on app icons and QR tiles.
- **components & motion:** flat `#E8913A` + `#1A1A1A` primary button (hover `#DB8330`), hairline secondary, filled `--danger` with `--ink-on-danger`, at most one `.btn-text` arrow per band, inline links underlined at rest, no frosted glass or fake window chrome, and zero decorative motion (`prefers-reduced-motion` always respected).
- **interactive exports:** `https://solstone.app/brand#system` and `#backdrop-studio` export SVG and PNG assets for the solar instrument, the field (all four doses) and custom backdrops locally in the browser with zero network calls.
