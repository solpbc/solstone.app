#!/bin/sh
# gen-brand-assets.sh — generate every solstone download on /brand.
#
#   make brand BRAND_SRC=/abs/path/to/brand-source
#
# The /brand page renders the marks on the page as inline SVG and offers each
# one as a download: SVG, a PNG ladder (16 to 1024 px), a true-vector PDF, the
# QR code masters, and solstone.zip. Those files are generated here from the
# canonical brand SVGs and committed. Nothing generates them at request time.
#
# This is its own explicit step on purpose. `make deploy` never runs it: the
# site deploys often, and an unrelated deploy must never republish a mark.
# Regenerate only when the brand source changes, review the diff, commit it,
# then deploy.
#
# It also writes the sticker print masters for /brand/stickers (see the
# sticker block below) and their own zip, solstone-stickers.zip. solstone.zip
# leaves them out, so it holds exactly what it held before stickers existed.
#
# Output lives under public/brand/assets/, never public/static/: /static/* is
# served immutable and content-stamped, while these paths are published URLs
# that people link to and must stay stable. File names are part of that
# contract; do not rename one.
#
# BRAND_SRC is the brand source tree (it holds solstone/mark.svg). It has no
# default: pass it explicitly.
#
# Output is deterministic (pinned mtimes and modes, normalized PDFs), so a
# rerun changes git only for source SVGs that actually changed.

set -eu

REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO/public/brand/assets"

if [ -z "${BRAND_SRC:-}" ]; then
  echo "gen-brand-assets: set BRAND_SRC=/abs/path/to/brand-source" >&2
  exit 1
fi
if [ ! -f "$BRAND_SRC/solstone/mark.svg" ]; then
  echo "gen-brand-assets: not a brand source tree (no solstone/mark.svg): $BRAND_SRC" >&2
  exit 1
fi

# One line per asset: "<asset-name> <source-svg-path-relative-to-BRAND_SRC>"
MANIFEST="
mark                              solstone/mark.svg
mark-white                        solstone/mark-white.svg
mark-black                        solstone/mark-black.svg
mark-connecting                   solstone/mark-connecting.svg
mark-attention                    solstone/mark-attention.svg
mark-paused                       solstone/mark-paused.svg
mark-offline                      solstone/mark-offline.svg
mark-error                        solstone/mark-error.svg
app-icon-cream-squircle           solstone/app-icon/app-icon-cream-squircle.svg
app-icon-cream                    solstone/app-icon/app-icon-cream.svg
app-icon-dark                     solstone/app-icon/app-icon-dark.svg
app-icon-watch                    solstone/app-icon/app-icon-watch.svg
app-icon-transparent              solstone/app-icon/app-icon-transparent.svg
journal-app-icon-cream-squircle   journal/app-icon/journal-app-icon-cream-squircle.svg
lockup-solstone-app               solstone/lockup-solstone-app.svg
lockup-solstone-app-white         solstone/lockup-solstone-app-white.svg
lockup-solstone-horizontal        solstone/lockup-solstone-horizontal.svg
lockup-solstone-horizontal-white  solstone/lockup-solstone-horizontal-white.svg
"

# SVG-only animated assets (published as vector masters without PNG/PDF ladders).
SVG_ONLY="
mark-connecting-animated          solstone/mark-connecting-animated.svg
"

LADDER="16 32 64 128 256 512 1024"
EPOCH="2026-01-01T00:00:00"

if ! command -v qpdf >/dev/null 2>&1; then
  echo "gen-brand-assets: qpdf is required (PDF determinism). install qpdf." >&2
  exit 1
fi
if ! command -v zip >/dev/null 2>&1; then
  echo "gen-brand-assets: zip is required." >&2
  exit 1
fi

if ! renderer_version="$(rsvg-convert --version)"; then
  echo "gen-brand-assets: the sticker masters need rsvg-convert (for sized PDF pages). install librsvg." >&2
  exit 1
fi
echo "gen-brand-assets: renderer = rsvg-convert ($renderer_version)"

# Pin the PDF creation date and ID across runs.
ZID="00000000000000000000000000000000"
PIID="31415926535897932384626433832795"  # qpdf --static-id constant
render_pdf() {
  src="$1"; dst="$2"; shift 2
  raw="$(mktemp --suffix=.pdf)"; qa="$(mktemp --suffix=.qdf)"
  qb="$(mktemp --suffix=.qdf)"; sc="$(mktemp --suffix=.pdf)"
  rsvg-convert -f pdf "$@" "$src" -o "$raw"
  qpdf --qdf --object-streams=disable "$raw" "$qa"
  sed "s#/CreationDate (D:[0-9]\{14\}[+-][0-9]\{2\}'[0-9]\{2\})#/CreationDate (D:20260101000000+00'00)#" "$qa" > "$qb"
  qpdf --static-id --object-streams=disable "$qb" "$sc"
  sed "s#/ID \[<[0-9a-f]\{32\}><$PIID>\]#/ID [<$ZID><$PIID>]#" "$sc" > "$dst"
  rm -f "$raw" "$qa" "$qb" "$sc"
}

# Strip XML comments from published SVGs so internal generator notes stay out of public assets.
copy_clean_svg() {
  node -e '
    const fs = require("fs");
    const raw = fs.readFileSync(process.argv[1], "utf8");
    const clean = raw
      .replace(/[ \t]*<!--[\s\S]*?-->[ \t]*\r?\n?/g, "")
      .replace(/\n{3,}/g, "\n\n");
    fs.writeFileSync(process.argv[2], clean);
  ' "$1" "$2"
}

rm -rf "$OUT"
BDIR="$OUT/solstone"
mkdir -p "$BDIR/svg" "$BDIR/png" "$BDIR/pdf" "$BDIR/qr"

echo "$MANIFEST" | while read -r name relsrc; do
  [ -n "${name:-}" ] || continue
  src="$BRAND_SRC/$relsrc"
  if [ ! -f "$src" ]; then
    echo "gen-brand-assets: missing source $src" >&2
    exit 1
  fi
  copy_clean_svg "$src" "$BDIR/svg/$name.svg"
  render_pdf "$BDIR/svg/$name.svg" "$BDIR/pdf/$name.pdf"
  for s in $LADDER; do
    rsvg-convert --keep-aspect-ratio -w "$s" -h "$s" "$BDIR/svg/$name.svg" -o "$BDIR/png/$name-$s.png"
  done
  echo "  solstone/$name  (svg + pdf + png x$(echo $LADDER | wc -w))"
done

echo "$SVG_ONLY" | while read -r name relsrc; do
  [ -n "${name:-}" ] || continue
  src="$BRAND_SRC/$relsrc"
  if [ ! -f "$src" ]; then
    echo "gen-brand-assets: missing source $src" >&2
    exit 1
  fi
  copy_clean_svg "$src" "$BDIR/svg/$name.svg"
  echo "  solstone/$name  (svg only)"
done

if [ ! -f "$REPO/scripts/brand-readme.txt" ]; then
  echo "gen-brand-assets: missing $REPO/scripts/brand-readme.txt" >&2
  exit 1
fi
cp "$REPO/scripts/brand-readme.txt" "$BDIR/README.txt"
echo "  solstone/README.txt"

# The QR code is a raster-backed styled code: a small render is unscannable,
# so it is never laddered. The masters are copied at their authored sizes.
QR_SRC="$BRAND_SRC/solstone/qr"
for f in "qr-solstone-app.svg" \
         "png/qr-cream-512.png"  "png/qr-cream-1024.png"  "png/qr-cream-2048.png" \
         "png/qr-white-512.png"  "png/qr-white-1024.png"  "png/qr-white-2048.png"; do
  if [ ! -f "$QR_SRC/$f" ]; then
    echo "gen-brand-assets: missing QR source $QR_SRC/$f" >&2
    exit 1
  fi
  case "$f" in
    *.svg) copy_clean_svg "$QR_SRC/$f" "$BDIR/qr/$(basename "$f")" ;;
    *)     cp "$QR_SRC/$f" "$BDIR/qr/" ;;
  esac
done
echo "  solstone/qr  (svg + cream/white png 512/1024/2048)"

# Sticker print masters for /brand/stickers: one PDF and one PNG per sticker,
# each at its reference print size. Every file scales; the size is where a
# print shop's uploader starts.
#   vec  a true-vector PDF of the SVG, plus a PNG at 1024 dpi
#   ren  an SVG rendered to a 1024 dpi PNG, with the PDF wrapping that PNG (the
#        app icon, whose files the stickers page describes as 2048 px)
#   raw  a scan-verified 2048 px PNG master (the QR codes): copied, and the PDF
#        wraps it; neither changes a pixel
# Each PNG's pHYs says 1024 dpi, so an uploader opens it at its print size.
# One line per sticker: "<name> <inches> <kind> <source relative to BRAND_SRC>"
STICKERS="
app-icon      2  ren  solstone/app-icon/app-icon-cream-squircle.svg
qr            2  raw  solstone/qr/png/qr-cream-2048.png
logo          2  vec  solstone/mark.svg
lockup        3  vec  solstone/lockup-solstone-app.svg
lockup-white  3  vec  solstone/lockup-solstone-app-white.svg
logo-white    2  vec  solstone/mark-white.svg
logo-black    2  vec  solstone/mark-black.svg
qr-white      2  raw  solstone/qr/png/qr-white-2048.png
"
STICKER_DPI=1024

# wrap_png_pdf <src.png> <inches> <dest.pdf>: the PNG on a square page of that
# size, embedded at its own pixel size (cairo does not resample it).
wrap_png_pdf() {
  png="$1"; inches="$2"; dst="$3"
  px="$(node -e 'const b=require("fs").readFileSync(process.argv[1]);console.log(b.readUInt32BE(16)+" "+b.readUInt32BE(20))' "$png")"
  w="${px% *}"; h="${px#* }"
  wrap="$(mktemp --suffix=.svg)"
  {
    printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="%s" height="%s" viewBox="0 0 %s %s">' "$w" "$h" "$w" "$h"
    printf '<image width="%s" height="%s" xlink:href="data:image/png;base64,' "$w" "$h"
    base64 -w0 "$png"
    printf '"/></svg>'
  } > "$wrap"
  render_pdf "$wrap" "$dst" -w "${inches}in" -h "${inches}in"
  rm -f "$wrap"
}

SDIR="$BDIR/stickers"
mkdir -p "$SDIR"
echo "$STICKERS" | while read -r name inches kind relsrc; do
  [ -n "${name:-}" ] || continue
  src="$BRAND_SRC/$relsrc"
  if [ ! -f "$src" ]; then
    echo "gen-brand-assets: missing sticker source $src" >&2
    exit 1
  fi
  base="$SDIR/solstone-sticker-$name-${inches}in"
  px=$((inches * STICKER_DPI))
  case "$kind" in
    vec)
      render_pdf "$src" "$base.pdf" --keep-aspect-ratio -h "${inches}in"
      rsvg-convert --keep-aspect-ratio -h "$px" "$src" -o "$base.png"
      ;;
    ren)
      rsvg-convert --keep-aspect-ratio -w "$px" -h "$px" "$src" -o "$base.png"
      wrap_png_pdf "$base.png" "$inches" "$base.pdf"
      ;;
    raw)
      cp "$src" "$base.png"
      wrap_png_pdf "$src" "$inches" "$base.pdf"
      ;;
    *)
      echo "gen-brand-assets: unknown sticker kind $kind" >&2
      exit 1
      ;;
  esac
  node "$REPO/scripts/png-dpi.mjs" "$STICKER_DPI" "$base.png"
  echo "  solstone/stickers/$name  (${inches} in pdf + png at $STICKER_DPI dpi)"
done

# Deterministic zips: pinned mode and mtime on every file, sorted entries, -X.
# solstone.zip leaves the sticker masters out; they have their own zip.
find "$OUT" -type f -exec chmod 644 {} +
find "$OUT" -type f -exec touch -d "$EPOCH" {} +
( cd "$OUT" && find solstone -path solstone/stickers -prune -o -type f -print | LC_ALL=C sort | zip -X -q solstone.zip -@ )
( cd "$BDIR" && find stickers -type f | LC_ALL=C sort | zip -X -q ../solstone-stickers.zip -@ )
for z in solstone.zip solstone-stickers.zip; do
  chmod 644 "$OUT/$z"
  touch -d "$EPOCH" "$OUT/$z"
done

echo "gen-brand-assets: done -> $OUT"
