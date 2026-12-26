// Animal check for one photo: MobileNetV3-Large (Keras Applications, ImageNet
// weights, Apache 2.0) with a small classifier head trained on Open Images
// (docs/ANIMAL_CHECK.md). Runs inside the function on TensorFlow.js + WebAssembly;
// no photo leaves Supabase and there is no paid service.
import { Buffer } from "node:buffer";
import { decode, init, setWasmPaths, tf } from "./vendor.js";
import { HEAD, JPEG_WASM, OPS, SIZE, TEST_JPEG, TEST_SCORE, TFJS_WASM, WEIGHTS } from "./model.js";

// deno-lint-ignore no-explicit-any
type Tensor = any;
type Quant = { o: number; s: number; shape: number[]; axis: number };
type Op = {
  t: string;
  i: number[];
  c?: number;
  s?: number;
  p?: unknown;
  k?: Quant;
  b?: { o: number; n: number };
};
type Layer = Op & { kernel?: Tensor; bias?: Tensor };

/** Longest edge accepted; the app sends at most 1280 px. */
const MAX_EDGE = 4096;

// A copy at offset 0, so typed arrays can be laid over it.
const bytes = (b64: string) => new Uint8Array(Buffer.from(b64, "base64"));

let layers: Promise<Layer[]> | null = null;

async function load(): Promise<Layer[]> {
  await init(await WebAssembly.compile(bytes(JPEG_WASM)));
  // TensorFlow.js reads its WebAssembly from a file here; /tmp is writable.
  const file = "/tmp/tfjs-backend-wasm-simd.wasm";
  await Deno.writeFile(file, bytes(TFJS_WASM));
  setWasmPaths({
    "tfjs-backend-wasm.wasm": file,
    "tfjs-backend-wasm-simd.wasm": file,
    "tfjs-backend-wasm-threaded-simd.wasm": file,
  });
  tf.env().set("WASM_HAS_MULTITHREAD_SUPPORT", false);
  await tf.setBackend("wasm");
  await tf.ready();
  const buf = bytes(WEIGHTS).buffer;
  const floats = (o: number, n: number) => new Float32Array(buf, o, n);
  // uint8 per output channel -> float32
  const kernel = (k: Quant): Tensor => {
    const n = k.shape.reduce((a, b) => a * b), ch = k.shape[k.axis];
    const inner = k.axis === 3 ? 1 : k.shape[3];
    const q = new Uint8Array(buf, k.o, n), lo = floats(k.s, ch), scale = floats(k.s + 4 * ch, ch);
    const out = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      const c = Math.floor(i / inner) % ch;
      out[i] = lo[c] + q[i] * scale[c];
    }
    return tf.tensor4d(out, k.shape as [number, number, number, number]);
  };
  return (JSON.parse(OPS) as Op[]).map((o) => ({
    ...o,
    kernel: o.k && kernel(o.k),
    bias: o.b && tf.tensor1d(floats(o.b.o, o.b.n)),
  }));
}

function apply(o: Layer, a: Tensor, b: Tensor | number): Tensor {
  switch (o.t) {
    case "conv":
      return tf.add(tf.conv2d(a, o.kernel, o.s, o.p), o.bias);
    case "dw":
      return tf.add(tf.depthwiseConv2d(a, o.kernel, o.s, o.p), o.bias);
    case "relu":
      return tf.relu(a);
    case "relu6":
      return tf.relu6(a);
    case "hard_silu":
      return tf.mul(a, tf.div(tf.relu6(tf.add(a, 3)), 6));
    case "pad":
      return tf.pad(a, [[0, 0], ...(o.p as [number, number][]), [0, 0]]);
    case "gap":
      return tf.mean(a, [1, 2], true);
    case "add":
      return tf.add(a, b);
    case "mul":
      return tf.mul(a, b);
    default:
      throw new Error(`unknown op ${o.t}`);
  }
}

/** The network's 960 image features. Every result is freed after its last
 * use: a function has only 256 MB of memory. */
function features(net: Layer[], input: Tensor): Tensor {
  const last: number[] = [];
  net.forEach((o, n) => o.i.forEach((i) => last[i] = n));
  const v: Tensor[] = [input];
  net.forEach((o, n) => {
    v.push(tf.tidy(() => apply(o, v[o.i[0]], o.i.length > 1 ? v[o.i[1]] : o.c!)));
    for (const i of new Set(o.i)) if (last[i] === n) v[i].dispose();
  });
  const out = tf.mean(v[v.length - 1], [1, 2]);
  v[v.length - 1].dispose();
  return out;
}

/** Area-average resize of a crop to SIZE x SIZE, scaled to -1..1. */
function view(d: Uint8ClampedArray, stride: number, x: number, y: number, w: number, h: number) {
  const out = new Float32Array(SIZE * SIZE * 3);
  for (let j = 0; j < SIZE; j++) {
    const y0 = (j * h) / SIZE, y1 = ((j + 1) * h) / SIZE;
    for (let i = 0; i < SIZE; i++) {
      const x0 = (i * w) / SIZE, x1 = ((i + 1) * w) / SIZE;
      let r = 0, g = 0, b = 0, sum = 0;
      for (let yy = Math.floor(y0); yy < Math.min(Math.ceil(y1), h); yy++) {
        const wy = Math.min(yy + 1, y1) - Math.max(yy, y0);
        for (let xx = Math.floor(x0); xx < Math.min(Math.ceil(x1), w); xx++) {
          const wt = wy * (Math.min(xx + 1, x1) - Math.max(xx, x0));
          const p = ((yy + y) * stride + xx + x) * 4;
          r += d[p] * wt;
          g += d[p + 1] * wt;
          b += d[p + 2] * wt;
          sum += wt;
        }
      }
      const q = (j * SIZE + i) * 3;
      out[q] = r / sum / 127.5 - 1;
      out[q + 1] = g / sum / 127.5 - 1;
      out[q + 2] = b / sum / 127.5 - 1;
    }
  }
  return out;
}

/** Width and height from the JPEG header, before anything is decoded. */
export function jpegSize(b: Uint8Array): [number, number] | null {
  if (b[0] !== 0xff || b[1] !== 0xd8) return null;
  let i = 2;
  while (i + 9 < b.length) {
    if (b[i] !== 0xff) return null;
    const m = b[i + 1];
    if (m === 0xff) {
      i++;
      continue;
    }
    if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) {
      return [(b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6]];
    }
    i += 2 + ((b[i + 2] << 8) | b[i + 3]);
  }
  return null;
}

/** 0 (no animal) to 1 (animal). A file that is not a usable JPEG scores 0. */
export async function animalScore(file: Uint8Array): Promise<number> {
  const size = jpegSize(file);
  if (!size || Math.min(...size) < 16 || Math.max(...size) > MAX_EDGE) return 0;
  const net = await (layers ??= load().catch((e) => {
    layers = null;
    throw e;
  }));
  let img: ImageData;
  try {
    img = await decode(file.slice().buffer);
  } catch {
    return 0;
  }
  const { width: w, height: h, data } = img;
  const score = async (x: number, y: number, cw: number, ch: number) => {
    const input = tf.tensor4d(view(data, w, x, y, cw, ch), [1, SIZE, SIZE, 3]);
    const f = features(net, input);
    const values = await f.data();
    f.dispose();
    let z = HEAD.bias;
    for (let i = 0; i < values.length; i++) z += values[i] * HEAD.weights[i];
    return 1 / (1 + Math.exp(-z));
  };
  // The whole photo first. If that is not clearly an animal, look closer at
  // both ends and the middle: small pets, or a pet in somebody's arms.
  let best = await score(0, 0, w, h);
  if (best >= 0.9) return best;
  const m = Math.min(w, h), z = Math.floor(m * 0.6);
  for (const [x, y, side] of [[0, 0, m], [w - m, h - m, m], [(w - z) >> 1, (h - z) >> 1, z]]) {
    best = Math.max(best, await score(x, y, side, side));
  }
  return best;
}

/** Checks the model on the server; answers the time in ms. */
export async function selfTest(): Promise<number> {
  const t = performance.now();
  const score = await animalScore(bytes(TEST_JPEG));
  if (Math.abs(score - TEST_SCORE) > 0.05) throw new Error(`score ${score}, expected ${TEST_SCORE}`);
  return Math.round(performance.now() - t);
}
