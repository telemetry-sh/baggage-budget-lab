import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const project = dirname(dirname(fileURLToPath(import.meta.url)));
const html = readFileSync(join(project, "public/index.html"), "utf8");
const css = readFileSync(join(project, "public/styles.css"), "utf8");
const js = readFileSync(join(project, "public/app.js"), "utf8");

const requiredIds = [
  "controls",
  "strategy-grid",
  "timeline-chart",
  "chart-legend",
  "metric-select",
  "global-score",
  "deep-score",
  "wire-score",
  "status-text",
  "join-key",
  "route-flow",
];

for (const id of requiredIds) {
  if (!html.includes(`id="${id}"`)) {
    throw new Error(`missing required UI node: ${id}`);
  }
}

const controls = [...html.matchAll(/data-param="([^"]+)"/g)].map((match) => match[1]);
if (controls.length !== 17 || new Set(controls).size !== 17) {
  throw new Error(`expected 17 unique controls, received ${controls.length}`);
}

if ((css.match(/@media\s*\(max-width:/g) || []).length < 3) {
  throw new Error("expected desktop, tablet, and mobile responsive contracts");
}

if (!css.includes("prefers-reduced-motion")) {
  throw new Error("missing reduced-motion treatment");
}

if (/<script(?![^>]*\bsrc=)/i.test(html) || /\sstyle="/i.test(html)) {
  throw new Error("inline script or style would violate the CSP");
}

for (const token of ["fetch(", "createElementNS", "URLSearchParams", "aria-busy"]) {
  if (!js.includes(token)) {
    throw new Error(`interactive client is missing ${token}`);
  }
}

console.log("UI structure and responsive contract checks passed");
