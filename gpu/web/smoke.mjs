// SPDX-License-Identifier: MPL-2.0
// Smoke test for the web build (CI, Node): the wasm module instantiates, exports the API,
// and without WebGPU, creating a renderer fails with an error instead of trapping.
// Run after `wasm-bindgen --target web --out-dir web/pkg …` (see .github/workflows/gpu.yml).
import { readFile } from "node:fs/promises";
import init, { GCodeRenderer } from "./pkg/sk_gcode_render.js";

const wasm = await readFile(new URL("./pkg/sk_gcode_render_bg.wasm", import.meta.url));
await init({ module_or_path: wasm });

for (const name of ["create"]) {
  if (typeof GCodeRenderer[name] !== "function") throw new Error(`GCodeRenderer.${name} is missing`);
}
for (const name of ["setScene", "setColoring", "setFeatureColors", "resize", "draw", "gpuBytes", "description"]) {
  if (typeof GCodeRenderer.prototype[name] !== "function") throw new Error(`GCodeRenderer.prototype.${name} is missing`);
}

// Node has no window or WebGPU: look like a browser without navigator.gpu (wgpu checks for
// the global Window constructor, then reads navigator.gpu).
globalThis.Window ??= class Window {};
globalThis.navigator ??= {};
try {
  await GCodeRenderer.create({ width: 8, height: 8 });
  throw new Error("created a renderer without WebGPU");
} catch (error) {
  if (!(error instanceof Error) || !/GPU unavailable/.test(error.message)) throw error;
  console.log(`web smoke: passed (${error.message})`);
}
