#!/usr/bin/env python3
"""Real-browser Playwright layout, responsive, locale, contrast, and print gate for solstone.app.

Usage:
  uv run --with playwright python3 scripts/check-layout.py --base-url http://127.0.0.1:8787
  uv run --with playwright python3 scripts/check-layout.py --base-url https://solstone.app
"""
import argparse
import asyncio
import glob
import os
import sys
import time
from playwright.async_api import async_playwright

ENGLISH_ROUTES = [
    "/",
    "/install",
    "/download",
    "/download/mac",
    "/download/macos",
    "/download/windows",
    "/download/journal",
    "/download/journal/windows",
    "/download/android",
    "/mobile",
    "/gallery",
    "/features",
    "/features/custody",
    "/features/evidence",
    "/features/devices",
    "/tech",
    "/integrate",
    "/releases",
    "/releases/macos",
    "/releases/journal-macos",
    "/releases/windows",
    "/releases/linux",
    "/releases/android",
    "/blog/",
    "/blog/bluesky-and-atmosphere-in-your-journal/",
    "/blog/features-galore/",
    "/blog/v2-is-out/",
    "/brand",
    "/brand/logo",
    "/brand/dayground",
    "/brand/system",
    "/brand/stickers",
    "/join",
    "/404",
]

CORE_WIDTHS = [320, 375, 390, 768, 1024, 1081, 1376, 1440]
EXTRA_SEAM_WIDTHS = [640, 860, 960, 1080, 1280, 1920]
EXTRA_SEAM_ROUTES = {
    "/", "/tech", "/features", "/gallery", "/install", "/download",
    "/integrate", "/releases", "/blog/", "/blog/bluesky-and-atmosphere-in-your-journal/",
    "/brand", "/brand/logo", "/brand/dayground", "/brand/system", "/brand/stickers",
}

LOCALES = ["", "de", "es-419", "fr", "hi", "id", "it", "ja", "ko", "my", "pt-br", "te", "th", "zh-hans"]
LOCALE_WIDTHS = [320, 375, 390, 768, 1081, 1440]


def resolve_chrome_path():
    env_path = os.environ.get("PLAYWRIGHT_CHROME_PATH")
    if env_path and os.path.exists(env_path):
        return env_path
    candidates = sorted(
        glob.glob(os.path.expanduser("~/.cache/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell")),
        reverse=True,
    )
    return candidates[0] if candidates else None


EVAL_JS = r"""
({ checkContrast, checkBands }) => {
  const vw = window.innerWidth;
  const sw = document.documentElement.scrollWidth;

  function selOf(el) {
    if (!el || el.nodeType !== 1) return "";
    let s = el.tagName.toLowerCase();
    if (el.id) s += "#" + el.id;
    if (el.className && typeof el.className === "string") {
      const cls = el.className.trim().split(/\s+/).filter(Boolean).slice(0, 3);
      if (cls.length) s += "." + cls.join(".");
    }
    return s;
  }

  function isVis(el) {
    if (el.closest("[hidden]")) return false;
    const cs = getComputedStyle(el);
    if (cs.display === "none" || cs.visibility === "hidden" || parseFloat(cs.opacity) === 0) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }

  function clippedByScrollableAncestor(el) {
    let p = el.parentElement;
    while (p && p !== document.documentElement) {
      const cs = getComputedStyle(p);
      if (/(hidden|clip|auto|scroll)/.test(cs.overflowX)) {
        const pr = p.getBoundingClientRect();
        if (pr.right <= vw + 1 && pr.left >= -1) return true;
      }
      p = p.parentElement;
    }
    return false;
  }

  const overflowEls = [];
  if (sw > vw + 1) {
    for (const el of document.querySelectorAll("body *")) {
      if (!isVis(el)) continue;
      const r = el.getBoundingClientRect();
      if ((r.right > vw + 1.5 || r.left < -1.5) && !clippedByScrollableAncestor(el)) {
        overflowEls.push({
          sel: selOf(el),
          left: Math.round(r.left * 10) / 10,
          right: Math.round(r.right * 10) / 10,
          text: (el.innerText || "").trim().replace(/\s+/g, " ").slice(0, 40),
        });
      }
    }
    overflowEls.sort((a, b) => (b.right - vw) - (a.right - vw));
  }

  const header = document.querySelector(".site-header");
  let headerInfo = null;
  if (header && isVis(header)) {
    const hr = header.getBoundingClientRect();
    const bar = header.querySelector(".bar");
    const navItems = [...header.querySelectorAll(".site-nav a, .header-actions .btn-sm")].filter(isVis);
    const wrappedNav = navItems.filter(a => {
      const r = a.getBoundingClientRect();
      // Single-line nav link or .btn-sm never exceeds 44px height
      return a.getClientRects().length > 1 || r.height > 44;
    }).map(a => ({ sel: selOf(a), text: a.textContent.trim(), h: Math.round(a.getBoundingClientRect().height) }));
    headerInfo = {
      left: Math.round(hr.left),
      right: Math.round(hr.right),
      width: Math.round(hr.width),
      barOverflow: bar ? Math.max(0, bar.scrollWidth - bar.clientWidth) : 0,
      wrappedNav,
    };
  }

  const bandIssues = [];
  let bandCount = 0;
  if (checkBands && headerInfo) {
    const bands = [...document.querySelectorAll(".band")].filter(isVis);
    bandCount = bands.length;
    for (const b of bands) {
      const r = b.getBoundingClientRect();
      const ld = Math.round(r.left - headerInfo.left);
      const rd = Math.round(r.right - headerInfo.right);
      if (Math.abs(ld) > 2 || Math.abs(rd) > 2) {
        bandIssues.push({ sel: selOf(b), left: Math.round(r.left), right: Math.round(r.right), ld, rd });
      }
    }
  }

  const contrastIssues = [];
  let contrastChecked = 0;
  if (checkContrast) {
    function parseRGBA(str) {
      const m = str && str.match(/rgba?\((\d+(?:\.\d+)?),\s*(\d+(?:\.\d+)?),\s*(\d+(?:\.\d+)?)(?:,\s*(\d+(?:\.\d+)?))?\)/);
      if (!m) return null;
      return [parseFloat(m[1]), parseFloat(m[2]), parseFloat(m[3]), m[4] === undefined ? 1 : parseFloat(m[4])];
    }
    function composite(fg, bg) {
      const a = fg[3];
      return [fg[0]*a + bg[0]*(1-a), fg[1]*a + bg[1]*(1-a), fg[2]*a + bg[2]*(1-a), 1];
    }
    function relLum([r, g, b]) {
      const lin = [r, g, b].map(v => { v /= 255; return v <= 0.03928 ? v/12.92 : Math.pow((v+0.055)/1.055, 2.4); });
      return 0.2126*lin[0] + 0.7152*lin[1] + 0.0722*lin[2];
    }
    function ratio(c1, c2) {
      const l1 = relLum(c1), l2 = relLum(c2);
      return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
    }
    function effBg(el) {
      const layers = [];
      let cur = el;
      while (cur && cur.nodeType === 1) {
        const bg = parseRGBA(getComputedStyle(cur).backgroundColor);
        if (bg && bg[3] > 0.01) layers.push(bg);
        if (bg && bg[3] >= 0.99) break;
        cur = cur.parentElement;
      }
      const isDark = matchMedia("(prefers-color-scheme: dark)").matches;
      let acc = isDark ? [18, 16, 14, 1] : [254, 252, 248, 1];
      for (let i = layers.length - 1; i >= 0; i--) acc = composite(layers[i], acc);
      return acc;
    }

    const seen = new Set();
    for (const el of document.querySelectorAll("body *")) {
      if (!isVis(el)) continue;
      if (el.closest("svg, canvas, pre, code")) continue;
      const hasDirectText = [...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim().length > 0);
      if (!hasDirectText) continue;
      const cs = getComputedStyle(el);
      const fg = parseRGBA(cs.color);
      if (!fg || fg[3] < 0.05) continue;
      contrastChecked += 1;
      const bg = effBg(el);
      const fgComp = composite(fg, bg);
      const cr = ratio(fgComp, bg);
      const fs = parseFloat(cs.fontSize);
      const fw = parseInt(cs.fontWeight, 10) || 400;
      const need = (fs >= 24 || (fs >= 18.67 && fw >= 700)) ? 3.0 : 4.5;
      if (cr < need) {
        const key = selOf(el) + "|" + cs.color + "|" + bg.slice(0,3).map(Math.round).join(",");
        if (!seen.has(key)) {
          seen.add(key);
          contrastIssues.push({
            sel: selOf(el), cr: Math.round(cr*100)/100, need, fs: Math.round(fs),
            fg: cs.color, bg: `rgb(${bg.slice(0,3).map(Math.round).join(",")})`,
            text: el.textContent.trim().replace(/\s+/g, " ").slice(0, 35),
          });
        }
      }
    }
  }

  return {
    vw, sw,
    overflowPx: Math.max(0, sw - vw),
    overflowEls: overflowEls.slice(0, 4),
    header: headerInfo,
    bandCount,
    bandIssues: bandIssues.slice(0, 4),
    contrastChecked,
    contrastIssues: contrastIssues.slice(0, 6),
  };
}
"""


async def run_audit(base_url):
    failures = []
    stats = {"routes": 0, "checks": 0, "locales": 0}
    chrome = resolve_chrome_path()
    launch_kwargs = {"executable_path": chrome} if chrome else {}

    async with async_playwright() as p:
        browser = await p.chromium.launch(**launch_kwargs)
        sem = asyncio.Semaphore(4)

        # 1. All 34 English routes x widths (light + dark)
        async def check_route(route):
            async with sem:
                widths = sorted(set(CORE_WIDTHS + (EXTRA_SEAM_WIDTHS if route in EXTRA_SEAM_ROUTES else [])))
                expected_status = 404 if route == "/404" else 200
                ctx = await browser.new_context(viewport={"width": 1376, "height": 900}, color_scheme="light")
                page = await ctx.new_page()
                page_errs, console_errs = [], []
                page.on("pageerror", lambda e: page_errs.append(str(e)))
                page.on("console", lambda m: console_errs.append(m.text) if m.type == "error" and not (route == "/404" and "404" in m.text) else None)
                resp = await page.goto(base_url + route, wait_until="networkidle", timeout=25000)
                status = resp.status if resp else None
                if status != expected_status:
                    failures.append(f"[status] {route}: expected {expected_status}, got {status}")
                    await ctx.close()
                    return
                await page.evaluate("() => document.fonts ? document.fonts.ready : Promise.resolve()")
                await page.wait_for_timeout(120)

                for w in widths:
                    await page.set_viewport_size({"width": w, "height": 900 if w >= 768 else 844})
                    await page.wait_for_timeout(50)
                    d = await page.evaluate(EVAL_JS, {
                        "checkContrast": (w == 1376 and route != "/brand/logo"),
                        "checkBands": True,
                    })
                    stats["checks"] += 1
                    if d["overflowPx"] > 0:
                        failures.append(f"[overflow] {route} light@{w}: +{d['overflowPx']}px {d['overflowEls']}")
                    if d["header"] and (d["header"]["barOverflow"] > 0 or d["header"]["wrappedNav"]):
                        failures.append(f"[header] {route} light@{w}: {d['header']}")
                    if d["header"] and route not in ("/join", "/brand/logo") and d["bandCount"] == 0:
                        failures.append(f"[vacuous-bands] {route}@{w}: matched 0 .band elements")
                    if d["bandIssues"]:
                        failures.append(f"[band-align] {route}@{w}: {d['bandIssues']}")
                    if w == 1376 and route != "/brand/logo":
                        if d["contrastChecked"] == 0:
                            failures.append(f"[vacuous-contrast] {route} light: checked 0 text nodes")
                        for ci in d["contrastIssues"]:
                            failures.append(f"[contrast] {route} light: {ci}")

                if page_errs or console_errs:
                    failures.append(f"[console] {route}: page={page_errs[:2]} console={console_errs[:2]}")
                await ctx.close()

                # Dark mode at 390 and 1376
                dctx = await browser.new_context(viewport={"width": 1376, "height": 900}, color_scheme="dark")
                dpage = await dctx.new_page()
                d_page_errs, d_console_errs = [], []
                dpage.on("pageerror", lambda e: d_page_errs.append(str(e)))
                dpage.on("console", lambda m: d_console_errs.append(m.text) if m.type == "error" and not (route == "/404" and "404" in m.text) else None)
                dresp = await dpage.goto(base_url + route, wait_until="networkidle", timeout=25000)
                dstatus = dresp.status if dresp else None
                if dstatus != expected_status:
                    failures.append(f"[status-dark] {route}: expected {expected_status}, got {dstatus}")
                    await dctx.close()
                    return
                await dpage.evaluate("() => document.fonts ? document.fonts.ready : Promise.resolve()")
                await dpage.wait_for_timeout(120)
                for dw in (1376, 390):
                    await dpage.set_viewport_size({"width": dw, "height": 900 if dw >= 768 else 844})
                    await dpage.wait_for_timeout(50)
                    d = await dpage.evaluate(EVAL_JS, {
                        "checkContrast": (dw == 1376 and route != "/brand/logo"),
                        "checkBands": True,
                    })
                    stats["checks"] += 1
                    if d["overflowPx"] > 0:
                        failures.append(f"[overflow] {route} dark@{dw}: +{d['overflowPx']}px {d['overflowEls']}")
                    if d["header"] and (d["header"]["barOverflow"] > 0 or d["header"]["wrappedNav"]):
                        failures.append(f"[header] {route} dark@{dw}: {d['header']}")
                    if d["header"] and route not in ("/join", "/brand/logo") and d["bandCount"] == 0:
                        failures.append(f"[vacuous-bands] {route} dark@{dw}: matched 0 .band elements")
                    if d["bandIssues"]:
                        failures.append(f"[band-align] {route} dark@{dw}: {d['bandIssues']}")
                    if dw == 1376 and route != "/brand/logo":
                        if d["contrastChecked"] == 0:
                            failures.append(f"[vacuous-contrast] {route} dark: checked 0 text nodes")
                        for ci in d["contrastIssues"]:
                            failures.append(f"[contrast] {route} dark: {ci}")
                if d_page_errs or d_console_errs:
                    failures.append(f"[console-dark] {route}: page={d_page_errs[:2]} console={d_console_errs[:2]}")
                await dctx.close()
                stats["routes"] += 1

        await asyncio.gather(*[check_route(r) for r in ENGLISH_ROUTES])

        # 2. All 10 locales x header/overflow/menu/lang-picker
        async def check_locale(loc):
            async with sem:
                prefix = f"/{loc}" if loc else ""
                ctx = await browser.new_context(viewport={"width": 1440, "height": 900}, color_scheme="light")
                page = await ctx.new_page()
                resp = await page.goto(base_url + (prefix + "/" if prefix else "/"), wait_until="networkidle", timeout=25000)
                if not resp or resp.status != 200:
                    failures.append(f"[locale-status] /{loc}: {resp.status if resp else None}")
                    await ctx.close()
                    return
                await page.evaluate("() => document.fonts ? document.fonts.ready : Promise.resolve()")
                await page.wait_for_timeout(100)
                for w in LOCALE_WIDTHS:
                    await page.set_viewport_size({"width": w, "height": 900 if w >= 768 else 844})
                    await page.wait_for_timeout(50)
                    d = await page.evaluate(EVAL_JS, {"checkContrast": False, "checkBands": True})
                    stats["checks"] += 1
                    if d["overflowPx"] > 0:
                        failures.append(f"[locale-overflow] {loc or 'en'}@{w}: +{d['overflowPx']}px {d['overflowEls']}")
                    if d["header"] and (d["header"]["barOverflow"] > 0 or d["header"]["wrappedNav"]):
                        failures.append(f"[locale-header] {loc or 'en'}@{w}: {d['header']}")
                    if d["header"] and d["bandCount"] == 0:
                        failures.append(f"[locale-vacuous-bands] {loc or 'en'}@{w}: matched 0 .band elements")
                    if d["bandIssues"]:
                        failures.append(f"[locale-bands] {loc or 'en'}@{w}: {d['bandIssues']}")
                await ctx.close()
                stats["locales"] += 1

        await asyncio.gather(*[check_locale(loc) for loc in LOCALES])

        # 3. /tech all 3 views (+ active dhash ref & diff frames) x (320, 390, 768, 1376) x (light, dark)
        for scheme in ("light", "dark"):
            ctx = await browser.new_context(viewport={"width": 1376, "height": 900}, color_scheme=scheme)
            page = await ctx.new_page()
            for view, query, req_sel in (
                ("break", "view=break", None),
                ("instruments", "view=instruments&frame=0", ".dhash-bit.ref"),
                ("instruments", "view=instruments&frame=34", ".dhash-bit.flip"),
                ("trace", "view=trace", None),
            ):
                resp = await page.goto(f"{base_url}/tech?{query}", wait_until="networkidle", timeout=25000)
                if not resp or resp.status != 200:
                    failures.append(f"[tech-status] {query} {scheme}: {resp.status if resp else None}")
                    continue
                await page.wait_for_timeout(150)
                active_ok = await page.evaluate(
                    "([v, sel]) => { const el = document.getElementById('view-' + v); const vis = Boolean(el && !el.hidden && getComputedStyle(el).display !== 'none'); const cnt = sel ? document.querySelectorAll(sel).length : 1; return { vis, cnt }; }",
                    [view, req_sel],
                )
                if not active_ok["vis"] or active_ok["cnt"] == 0:
                    failures.append(f"[tech-vacuous] {query} {scheme}: {active_ok} (req_sel={req_sel})")
                widths = (1376,) if query.endswith("frame=34") else (320, 390, 768, 1376)
                for w in widths:
                    await page.set_viewport_size({"width": w, "height": 900 if w >= 768 else 844})
                    await page.wait_for_timeout(60)
                    d = await page.evaluate(EVAL_JS, {"checkContrast": (w == 1376), "checkBands": True})
                    stats["checks"] += 1
                    if d["overflowPx"] > 0:
                        failures.append(f"[tech-overflow] {query} {scheme}@{w}: +{d['overflowPx']}px {d['overflowEls']}")
                    if d["bandCount"] == 0:
                        failures.append(f"[tech-vacuous-bands] {query} {scheme}@{w}: 0 bands")
                    if d["bandIssues"]:
                        failures.append(f"[tech-bands] {query} {scheme}@{w}: {d['bandIssues']}")
                    if w == 1376 and d["contrastChecked"] == 0:
                        failures.append(f"[tech-vacuous-contrast] {query} {scheme}: 0 text nodes")
                    for ci in d["contrastIssues"]:
                        failures.append(f"[tech-contrast] {query} {scheme}: {ci}")
            await ctx.close()

        # 4. /install both branches & all 6 platform tabs at 320, 390, 1376 + h4 typography check
        ctx = await browser.new_context(viewport={"width": 320, "height": 844}, color_scheme="light")
        page = await ctx.new_page()
        resp = await page.goto(f"{base_url}/install", wait_until="networkidle", timeout=25000)
        if not resp or resp.status != 200:
            failures.append(f"[install-status] expected 200, got {resp.status if resp else None}")
        else:
            for w in (320, 390, 1376):
                await page.set_viewport_size({"width": w, "height": 900 if w >= 768 else 844})
                await page.wait_for_timeout(50)
                clicked_ids = set()
                for branch_id in ("#branch-start", "#branch-connect"):
                    await page.locator(branch_id).click()
                    await page.wait_for_timeout(50)
                    tabs = page.locator("[role='tab'], .platform-link")
                    tcount = await tabs.count()
                    for idx in range(tcount):
                        tab = tabs.nth(idx)
                        if await tab.is_visible():
                            tid = await tab.get_attribute("id") or f"idx-{idx}"
                            clicked_ids.add(tid)
                            await tab.click()
                            await page.wait_for_timeout(50)
                            d = await page.evaluate(EVAL_JS, {"checkContrast": False, "checkBands": True})
                            stats["checks"] += 1
                            if d["overflowPx"] > 0:
                                failures.append(f"[install-overflow] {branch_id} {tid}@{w}: +{d['overflowPx']}px {d['overflowEls']}")
                            if d["bandIssues"]:
                                failures.append(f"[install-bands] {branch_id} {tid}@{w}: {d['bandIssues']}")
                if len(clicked_ids) < 6:
                    failures.append(f"[install-tabs] @{w} expected >=6 distinct platform tabs across both branches, got {sorted(clicked_ids)}")
            await page.locator("#branch-start").click()
            await page.wait_for_timeout(50)
            h4_style = await page.evaluate("""() => {
                const h4 = [...document.querySelectorAll('h4')].find(e => !e.closest('[hidden]') && e.getBoundingClientRect().height > 0);
                if (!h4) return null;
                const cs = getComputedStyle(h4);
                return { fs: parseFloat(cs.fontSize), fw: parseInt(cs.fontWeight, 10) };
            }""")
            if not h4_style or h4_style["fs"] < 17.5 or h4_style["fw"] < 600:
                failures.append(f"[install-h4] expected h4 >= 18px/600, got {h4_style}")
        await ctx.close()

        # 5. /brand/logo plate clipping (320..1376 incl. 961 & 1001 seams) + print media check
        ctx = await browser.new_context(viewport={"width": 1376, "height": 900}, color_scheme="light")
        page = await ctx.new_page()
        resp = await page.goto(f"{base_url}/brand/logo", wait_until="networkidle", timeout=25000)
        if not resp or resp.status != 200:
            failures.append(f"[logo-status] expected 200, got {resp.status if resp else None}")
        for w in (320, 390, 768, 860, 960, 961, 1000, 1001, 1024, 1376):
            await page.set_viewport_size({"width": w, "height": 900})
            await page.wait_for_timeout(60)
            res = await page.evaluate("""() => {
                const plates = [...document.querySelectorAll('section.page')];
                const clips = [];
                for (const p of plates) {
                    if (p.scrollWidth > p.clientWidth + 1 || p.scrollHeight > p.clientHeight + 1) {
                        clips.push({ id: p.id, cw: p.clientWidth, sw: p.scrollWidth, ch: p.clientHeight, sh: p.scrollHeight });
                    }
                }
                return { count: plates.length, sw: document.documentElement.scrollWidth, vw: window.innerWidth, clips };
            }""")
            if res["count"] != 10:
                failures.append(f"[logo-plates] expected 10 plates, got {res['count']}")
            if res["sw"] > res["vw"] + 1:
                failures.append(f"[logo-overflow] @{w}: +{res['sw'] - res['vw']}px")
            if res["clips"]:
                failures.append(f"[logo-clip] @{w}: {res['clips']}")
        # Portrait & landscape print check: @media screen and (max-width: 960px) must NOT trigger in print
        await page.emulate_media(media="print")
        for pw, ph in ((1056, 816), (816, 1056)):
            await page.set_viewport_size({"width": pw, "height": ph})
            await page.wait_for_timeout(60)
            print_ok = await page.evaluate("""() => {
                const tick = document.querySelector('#p6 .radial-tick');
                const axis = document.querySelector('#p6 .radial-track .axis');
                return {
                    tickPos: tick ? getComputedStyle(tick).position : null,
                    axisDisp: axis ? getComputedStyle(axis).display : null,
                };
            }""")
            if print_ok["tickPos"] != "absolute" or print_ok["axisDisp"] == "none":
                failures.append(f"[logo-print] {pw}x{ph}: print Plate 6 broken {print_ok}")
        await ctx.close()

        # 6. /releases: .rel-links inside .band, sticky at 1376px, static at 390px, anchor scroll clearance
        ctx = await browser.new_context(viewport={"width": 1376, "height": 900}, color_scheme="light")
        page = await ctx.new_page()
        resp = await page.goto(f"{base_url}/releases", wait_until="networkidle", timeout=25000)
        if not resp or resp.status != 200:
            failures.append(f"[releases-status] expected 200, got {resp.status if resp else None}")
        rel_check = await page.evaluate("""() => {
            const links = document.querySelector('nav.rel-links');
            const insideBand = Boolean(links && links.closest('.band'));
            const sw = document.querySelector('.stream-switch-wrap');
            const swPos1376 = sw ? getComputedStyle(sw).position : null;
            window.scrollTo(0, 700);
            const swTopAfterScroll = sw ? Math.round(sw.getBoundingClientRect().top) : null;
            const swHeight = sw ? Math.round(sw.getBoundingClientRect().height) : null;
            const firstH2 = document.querySelector('.release h2[id]');
            let anchorClear = false;
            let anchorDetail = { missingH2: !firstH2, missingSw: !sw };
            if (firstH2 && sw) {
                firstH2.scrollIntoView({ block: 'start' });
                const h2Top = Math.round(firstH2.getBoundingClientRect().top);
                const swBottom = Math.round(sw.getBoundingClientRect().bottom);
                anchorClear = h2Top >= swBottom - 2;
                anchorDetail = { id: firstH2.id, h2Top, swBottom };
            }
            return { insideBand, swPos1376, swTopAfterScroll, swHeight, anchorClear, anchorDetail };
        }""")
        if not rel_check["insideBand"]:
            failures.append(f"[releases-panel] .rel-links sits outside .band")
        if rel_check["swPos1376"] != "sticky" or rel_check["swTopAfterScroll"] is None or abs(rel_check["swTopAfterScroll"] - 8) > 3:
            failures.append(f"[releases-sticky] @1376 expected sticky top~8, got {rel_check}")
        if not rel_check["anchorClear"]:
            failures.append(f"[releases-anchor] sticky switcher covers anchor h2: {rel_check['anchorDetail']}")
        await page.set_viewport_size({"width": 390, "height": 844})
        await page.wait_for_timeout(60)
        sw_pos_390 = await page.evaluate("() => { const el = document.querySelector('.stream-switch-wrap'); return el ? getComputedStyle(el).position : null; }")
        if sw_pos_390 is None:
            failures.append("[releases-sticky-mobile] @390 missing .stream-switch-wrap")
        elif sw_pos_390 == "sticky":
            failures.append("[releases-sticky-mobile] @390 should not be sticky")
        await ctx.close()

        # 7. Touch target spot checks at 375px
        ctx = await browser.new_context(viewport={"width": 375, "height": 844}, color_scheme="light")
        page = await ctx.new_page()
        for path, sel in (
            ("/", ".site-header .lockup"),
            ("/", ".site-footer nav a"),
            ("/brand", ".brand .dl a, .brand .copy-btn"),
            ("/brand/stickers", ".stks .dl a, .stks .copy-btn"),
            ("/releases", ".ss-pill"),
        ):
            await page.goto(base_url + path, wait_until="networkidle", timeout=25000)
            res = await page.evaluate("""(sel) => {
                const els = [...document.querySelectorAll(sel)].filter(e => getComputedStyle(e).display !== 'none' && e.getBoundingClientRect().width > 0);
                const bad = els.filter(e => e.getBoundingClientRect().height < 43.5).map(e => ({ text: e.textContent.trim().slice(0,25), h: Math.round(e.getBoundingClientRect().height) }));
                return { count: els.length, bad: bad.slice(0, 4) };
            }""", sel)
            if res["count"] == 0:
                failures.append(f"[touch-vacuous] {path} matched 0 elements for {sel}")
            elif res["bad"]:
                failures.append(f"[touch-target] {path} {sel} < 44px: {res['bad']}")
        await ctx.close()

        await browser.close()

    return failures, stats


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base-url", default="http://127.0.0.1:8787")
    args = parser.parse_args()
    base = args.base_url.rstrip("/")
    t0 = time.time()
    failures, stats = asyncio.run(run_audit(base))
    dt = round(time.time() - t0, 1)
    if failures:
        print(f"FAIL ({len(failures)} issue(s), {stats['routes']} routes, {stats['locales']} locales, {stats['checks']} checks in {dt}s):", file=sys.stderr)
        for f in failures:
            print("  -", f, file=sys.stderr)
        sys.exit(1)
    print(f"PASS ({stats['routes']} English routes, {stats['locales']} locales, {stats['checks']} viewport/mode checks in {dt}s)")


if __name__ == "__main__":
    main()
