#!/usr/bin/env node
// png-dpi.mjs — set a PNG's print resolution (its pHYs chunk) in place.
//
//   node scripts/png-dpi.mjs <dpi> <file.png>...
//
// Print shops read pHYs to decide how large an uploaded PNG is, so a 2048 px
// sticker master marked 1024 dpi opens at 2 in. Only the pHYs chunk changes:
// any existing one is dropped and a new one goes right after IHDR. The image
// data (IDAT) is copied byte for byte, so no pixel moves.
import { readFileSync, writeFileSync } from 'node:fs';
import { crc32 } from 'node:zlib';

const SIG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}

export function setDpi(png, dpi) {
  if (!png.subarray(0, 8).equals(SIG)) throw new Error('not a PNG');
  const ppm = Math.round(dpi / 0.0254);
  const phys = Buffer.alloc(9);
  phys.writeUInt32BE(ppm, 0);
  phys.writeUInt32BE(ppm, 4);
  phys[8] = 1; // unit: metre
  const out = [SIG];
  let off = 8;
  while (off < png.length) {
    const len = png.readUInt32BE(off);
    const type = png.toString('latin1', off + 4, off + 8);
    const end = off + 12 + len;
    if (type !== 'pHYs') out.push(png.subarray(off, end));
    if (type === 'IHDR') out.push(chunk('pHYs', phys));
    off = end;
  }
  return Buffer.concat(out);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [dpiArg, ...files] = process.argv.slice(2);
  const dpi = Number(dpiArg);
  if (!(dpi > 0) || files.length === 0) {
    console.error('usage: node scripts/png-dpi.mjs <dpi> <file.png>...');
    process.exit(1);
  }
  for (const file of files) writeFileSync(file, setDpi(readFileSync(file), dpi));
}
