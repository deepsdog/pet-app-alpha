// Libraries used by check-post-photo in one small file (vendor.js, made with the
// esbuild line in README.md). Importing them from npm inside the function would make
// its bundle 80 MB; the limit is 20 MB.
import {
  add, conv2d, depthwiseConv2d, div, env, mean, mul, pad, ready, relu, relu6, setBackend, tensor1d, tensor4d, tidy,
} from "@tensorflow/tfjs-core";
export const tf = {
  add, conv2d, depthwiseConv2d, div, env, mean, mul, pad, ready, relu, relu6, setBackend, tensor1d, tensor4d, tidy,
};
export { setWasmPaths } from "@tensorflow/tfjs-backend-wasm";
export { default as decode, init } from "@jsquash/jpeg/decode.js";
