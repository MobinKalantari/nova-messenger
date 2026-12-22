// Generates the NOVA brand icon as a PNG with no dependencies.
// Usage: node scripts/make_icon.mjs [outPath] [size]
import { deflateSync } from 'node:zlib';
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';

const out = process.argv[2] || 'apps/nova_flutter/assets/logo.png';
const SIZE = Number(process.argv[3] || 512);
const SS = 2; // supersampling factor
const N = SIZE * SS;

function lerp(a, b, t) { return a + (b - a) * t; }
function mix(c1, c2, t) { return [lerp(c1[0], c2[0], t), lerp(c1[1], c2[1], t), lerp(c1[2], c2[2], t)]; }
function distSeg(px, py, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)));
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}
function insideRoundRect(x, y, w, h, r) {
  if (x < 0 || y < 0 || x > w || y > h) return false;
  const cx = Math.min(Math.max(x, r), w - r);
  const cy = Math.min(Math.max(y, r), h - r);
  return Math.hypot(x - cx, y - cy) <= r || (x >= r && x <= w - r) || (y >= r && y <= h - r);
}

const violet = [124, 77, 255], cyan = [34, 211, 238];
const bg1 = [11, 11, 20], bg2 = [26, 19, 54];

// N geometry in unit coordinates (0..1)
const stroke = 0.085;
const bars = [
  { x0: 0.29, x1: 0.29 + stroke, y0: 0.25, y1: 0.75 },
  { x0: 0.71 - stroke, x1: 0.71, y0: 0.25, y1: 0.75 },
];
const diag = { ax: 0.29 + stroke / 2, ay: 0.27, bx: 0.71 - stroke / 2, by: 0.73 };

function sample(u, v) {
  // Returns [r,g,b,a] at unit coords u,v.
  const inside = insideRoundRect(u, v, 1, 1, 0.22);
  if (!inside) return [0, 0, 0, 0];
  // background diagonal gradient
  const t = Math.min(1, Math.max(0, (u + v) / 2));
  let col = mix(bg1, bg2, t);
  // distance to N shape
  const d = Math.min(
    ...bars.map(b => {
      const dx = Math.max(b.x0 - u, 0, u - b.x1);
      const dy = Math.max(b.y0 - v, 0, v - b.y1);
      return Math.hypot(dx, dy);
    }),
    distSeg(u, v, diag.ax, diag.ay, diag.bx, diag.by) - stroke * 0.42,
  );
  const ink = mix(violet, cyan, Math.min(1, Math.max(0, (u - 0.25) / 0.5)));
  if (d <= 0) {
    col = ink;
  } else {
    // soft glow around the letter
    const glow = Math.exp(-d * 26) * 0.55 + Math.exp(-d * 9) * 0.18;
    col = mix(col, ink, Math.min(1, glow));
  }
  return [col[0], col[1], col[2], 255];
}

// Render RGBA with supersampling (box filter)
const raw = Buffer.alloc(SIZE * SIZE * 4);
for (let y = 0; y < SIZE; y++) {
  for (let x = 0; x < SIZE; x++) {
    let r = 0, g = 0, b = 0, a = 0;
    for (let sy = 0; sy < SS; sy++) {
      for (let sx = 0; sx < SS; sx++) {
        const u = (x + (sx + 0.5) / SS) / SIZE;
        const v = (y + (sy + 0.5) / SS) / SIZE;
        const c = sample(u, v);
        const af = c[3] / 255;
        r += c[0] * af; g += c[1] * af; b += c[2] * af; a += c[3];
      }
    }
    const n = SS * SS;
    const alpha = a / n;
    const af = alpha / 255 || 1;
    const i = (y * SIZE + x) * 4;
    raw[i] = Math.round(Math.min(255, r / n / af));
    raw[i + 1] = Math.round(Math.min(255, g / n / af));
    raw[i + 2] = Math.round(Math.min(255, b / n / af));
    raw[i + 3] = Math.round(alpha);
  }
}

// Encode PNG
const crcTable = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();
function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = crcTable[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, 'ascii'), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}
const ihdr = Buffer.alloc(13);
ihdr.writeUInt32BE(SIZE, 0); ihdr.writeUInt32BE(SIZE, 4);
ihdr[8] = 8; ihdr[9] = 6; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
const stride = SIZE * 4;
const scan = Buffer.alloc((stride + 1) * SIZE);
for (let y = 0; y < SIZE; y++) {
  scan[y * (stride + 1)] = 0;
  raw.copy(scan, y * (stride + 1) + 1, y * stride, (y + 1) * stride);
}
const png = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  chunk('IHDR', ihdr),
  chunk('IDAT', deflateSync(scan, { level: 9 })),
  chunk('IEND', Buffer.alloc(0)),
]);
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, png);
console.log(`wrote ${out} (${SIZE}x${SIZE}, ${png.length} bytes)`);
