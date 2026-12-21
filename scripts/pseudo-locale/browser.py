#!/usr/bin/env python3
"""Offline synthetic en-XA Playwright renderer and visual/overflow verifier.

Serves pre-rendered HTML and local static assets (public/ + account/src/) over
127.0.0.1 while aborting all external network requests. Writes PNG captures for
both solstone.app and services.solstone.app into --out-dir and fails on
horizontal overflow, console/page errors, or non-200 local loads.
"""
import argparse
import glob
import json
import os
import sys
from pathlib import Path
from playwright.sync_api import sync_playwright


def resolve_chrome():
    for env_key in ("PLAYWRIGHT_CHROMIUM_EXECUTABLE", "PLAYWRIGHT_CHROME_PATH"):
        p = os.environ.get(env_key)
        if p and os.path.exists(p):
            return p
    patterns = [
        "~/.cache/ms-playwright/chromium-*/chrome-linux64/chrome",
        "~/.cache/ms-playwright/chromium-*/chrome-linux/chrome",
        "~/.cache/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell",
    ]
    for pat in patterns:
        hits = sorted(glob.glob(os.path.expanduser(pat)), reverse=True)
        if hits:
            return hits[0]
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--out-dir", required=True)
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    pages = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
    chrome = resolve_chrome()
    launch_kwargs = {"executable_path": chrome} if chrome else {}

    base = args.base_url.rstrip("/")
    results = []
    errors = []

    with sync_playwright() as p:
        browser = p.chromium.launch(**launch_kwargs)
        for item in pages:
            slug = item["slug"]
            path = item["path"]
            widths = item.get("widths", [390, 1280])
            for w in widths:
                h = 844 if w <= 420 else 800
                ctx = browser.new_context(viewport={"width": w, "height": h}, color_scheme="light")
                page = ctx.new_page()
                page_errs = []
                console_errs = []

                def block_external(route):
                    url = route.request.url
                    if url.startswith(base) or url.startswith("data:") or url.startswith("blob:"):
                        route.continue_()
                    else:
                        route.abort()

                page.route("**/*", block_external)
                page.on("pageerror", lambda e: page_errs.append(str(e)))
                page.on("response", lambda r: console_errs.append(f"HTTP {r.status} {r.url}") if r.url.startswith(base) and r.status >= 400 else None)
                page.on("console", lambda m: console_errs.append(m.text) if m.type == "error" and "ERR_FAILED" not in m.text and "status of 404" not in m.text else None)

                resp = page.goto(f"{base}{path}", wait_until="load", timeout=20000)
                status = resp.status if resp else 0
                page.evaluate("() => document.fonts ? document.fonts.ready : Promise.resolve()")
                page.wait_for_timeout(80)

                metrics = page.evaluate("""() => {
                    const vw = window.innerWidth;
                    const sw = document.documentElement.scrollWidth;
                    const overflow = Math.max(0, sw - vw);
                    const badEls = [];
                    if (overflow > 1) {
                        for (const el of document.querySelectorAll('body *')) {
                            const r = el.getBoundingClientRect();
                            if (r.width === 0 || r.height === 0) continue;
                            if (r.right > vw + 1.5 || r.left < -1.5) {
                                let p = el.parentElement;
                                let clipped = false;
                                while (p && p !== document.documentElement) {
                                    const ov = getComputedStyle(p).overflowX;
                                    if (/(hidden|clip|auto|scroll)/.test(ov)) {
                                        const pr = p.getBoundingClientRect();
                                        if (pr.right <= vw + 1 && pr.left >= -1) { clipped = true; break; }
                                    }
                                    p = p.parentElement;
                                }
                                if (!clipped) {
                                    badEls.push({ tag: el.tagName.toLowerCase(), cls: String(el.className || '').slice(0, 40), right: Math.round(r.right), text: (el.innerText || '').trim().slice(0, 35) });
                                }
                            }
                        }
                    }
                    return { vw, sw, overflow, badEls: badEls.slice(0, 5), title: document.title.slice(0, 60) };
                }""")

                png_path = out_dir / f"{slug}-{w}.png"
                page.screenshot(path=str(png_path), full_page=False)
                results.append({
                    "slug": slug,
                    "width": w,
                    "status": status,
                    "overflow": metrics["overflow"],
                    "png": str(png_path),
                })

                if status != 200:
                    errors.append(f"[{slug}@{w}] HTTP {status}")
                if metrics["overflow"] > 1:
                    errors.append(f"[{slug}@{w}] horizontal overflow +{metrics['overflow']}px: {metrics['badEls']}")
                if page_errs:
                    errors.append(f"[{slug}@{w}] pageerror: {page_errs[:2]}")
                if console_errs:
                    errors.append(f"[{slug}@{w}] console.error: {console_errs[:2]}")
                ctx.close()
        browser.close()

    print(json.dumps({"captured": len(results), "results": results, "errors": errors}, indent=2))
    if errors:
        sys.exit(1)


if __name__ == "__main__":
    main()
