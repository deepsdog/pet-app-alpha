// The network's 960 features per photo, computed with the same operations as
// supabase/functions/check-post-photo/vision.ts.
// Usage: node features.mjs <part> <parts> full|crop
//   full: the whole photo; crop: both ends and the middle.
import * as tf from "@tensorflow/tfjs-core";
import "@tensorflow/tfjs-backend-wasm";
import decode, { init } from "@jsquash/jpeg/decode.js";
import fs from "node:fs";

const SIZE = 256;
await init(await WebAssembly.compile(fs.readFileSync("node_modules/@jsquash/jpeg/codec/dec/mozjpeg_dec.wasm")));
await tf.setBackend("wasm");
await tf.ready();

const file = fs.readFileSync("weights.bin");
const buf = file.buffer.slice(file.byteOffset, file.byteOffset + file.length);
const floats = (o, n) => new Float32Array(buf, o, n);

function kernel(k) {
  const n = k.shape.reduce((a, b) => a * b), ch = k.shape[k.axis];
  const inner = k.axis === 3 ? 1 : k.shape[3];
  const q = new Uint8Array(buf, k.o, n), lo = floats(k.s, ch), scale = floats(k.s + 4 * ch, ch);
  const out = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const c = Math.floor(i / inner) % ch;
    out[i] = lo[c] + q[i] * scale[c];
  }
  return tf.tensor4d(out, k.shape);
}

const net = JSON.parse(fs.readFileSync("ops.json", "utf8")).map((o) => ({
  ...o,
  kernel: o.k && kernel(o.k),
  bias: o.b && tf.tensor1d(floats(o.b.o, o.b.n)),
}));

const apply = {
  conv: (o, a) => tf.add(tf.conv2d(a, o.kernel, o.s, o.p), o.bias),
  dw: (o, a) => tf.add(tf.depthwiseConv2d(a, o.kernel, o.s, o.p), o.bias),
  relu: (_, a) => tf.relu(a),
  relu6: (_, a) => tf.relu6(a),
  hard_silu: (_, a) => tf.mul(a, tf.div(tf.relu6(tf.add(a, 3)), 6)),
  pad: (o, a) => tf.pad(a, [[0, 0], ...o.p, [0, 0]]),
  gap: (_, a) => tf.mean(a, [1, 2], true),
  add: (_, a, b) => tf.add(a, b),
  mul: (_, a, b) => tf.mul(a, b),
};
const features = (input) =>
  tf.tidy(() => {
    const v = [input];
    for (const o of net) v.push(apply[o.t](o, v[o.i[0]], o.i.length > 1 ? v[o.i[1]] : o.c));
    return tf.mean(v[v.length - 1], [1, 2]);
  });

/** Area-average resize of a crop to SIZE x SIZE, scaled to -1..1. */
function view(d, stride, x, y, w, h) {
  const out = new Float32Array(SIZE * SIZE * 3);
  for (let j = 0; j < SIZE; j++) {
    const y0 = (j * h) / SIZE, y1 = ((j + 1) * h) / SIZE;
    for (let i = 0; i < SIZE; i++) {
      const x0 = (i * w) / SIZE, x1 = ((i + 1) * w) / SIZE;
      const c = [0, 0, 0];
      let sum = 0;
      for (let yy = Math.floor(y0); yy < Math.min(Math.ceil(y1), h); yy++) {
        const wy = Math.min(yy + 1, y1) - Math.max(yy, y0);
        for (let xx = Math.floor(x0); xx < Math.min(Math.ceil(x1), w); xx++) {
          const wt = wy * (Math.min(xx + 1, x1) - Math.max(xx, x0));
          const p = ((yy + y) * stride + xx + x) * 4;
          for (let k = 0; k < 3; k++) c[k] += d[p + k] * wt;
          sum += wt;
        }
      }
      for (let k = 0; k < 3; k++) out[(j * SIZE + i) * 3 + k] = c[k] / sum / 127.5 - 1;
    }
  }
  return out;
}

const [part, parts, mode] = process.argv.slice(2);
const ids = fs.readFileSync(`${mode}.txt`, "utf8").trim().split("\n").filter((_, i) => i % +parts === +part);
const perPhoto = mode === "full" ? 1 : 3;
const out = new Float32Array(ids.length * perPhoto * 960);
let n = 0;
for (const id of ids) {
  const { data, width: w, height: h } = await decode(new Uint8Array(fs.readFileSync(`img/${id}.jpg`)).buffer);
  const m = Math.min(w, h), z = Math.floor(m * 0.6);
  const views = mode === "full"
    ? [[0, 0, w, h]]
    : [[0, 0, m, m], [w - m, h - m, m, m], [(w - z) >> 1, (h - z) >> 1, z, z]];
  for (const [x, y, cw, ch] of views) {
    const input = tf.tensor4d(view(data, w, x, y, cw, ch), [1, SIZE, SIZE, 3]);
    const f = features(input);
    out.set(f.dataSync(), 960 * n++);
    input.dispose();
    f.dispose();
  }
}
fs.writeFileSync(`js_${mode}_${part}.bin`, Buffer.from(out.buffer));
