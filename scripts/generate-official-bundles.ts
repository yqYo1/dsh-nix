#!/usr/bin/env node
// @ts-nocheck
// Regenerate lib/official-bundles.json and the README bundle list from a
// built dsh installation.
// Usage: node --experimental-strip-types scripts/generate-official-bundles.ts <dsh-install>
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const install = resolve(process.argv[2] ?? "");
if (!install) {
  console.error("usage: generate-official-bundles.ts <dsh-install>");
  process.exit(2);
}
const candidates = [
  join(install, "packages/util/official-bundles/lib/index.js"),
  join(install, "node_modules/@deepseek-ai/dsh-official-bundles/lib/index.js"),
];
const modulePath = candidates.find((candidate) => existsSync(candidate));
if (!modulePath) {
  console.error(`official-bundles export not found under ${install}`);
  process.exit(2);
}
const mod = await import(pathToFileURL(modulePath).href);
const profileTemplates = Object.fromEntries(
  Object.entries(mod.PROFILE_TEMPLATES).map(([name, value]) => [
    name,
    Array.isArray(value) ? value : value.bundles,
  ]),
);
const catalog = {
  profileTemplates,
  optional: mod.OPTIONAL_BUNDLES,
  onDemand: mod.ON_DEMAND_BUNDLES,
};
if (
  !Array.isArray(catalog.optional) ||
  !Array.isArray(catalog.onDemand) ||
  Object.values(profileTemplates).some((bundles) => !Array.isArray(bundles))
) {
  console.error("official-bundles export has an unexpected shape");
  process.exit(2);
}
writeFileSync(
  join(import.meta.dirname, "..", "lib", "official-bundles.json"),
  JSON.stringify(catalog, null, 2) + "\n",
);

// Keep the public catalog section in lockstep with the built installation.
// The updater owns this section: an upstream release can add, remove, or
// rename bundles without requiring a hand-edited README.
const README_START = "- **bundles of the shipped profile templates**";
const README_END = "In-box dsh bundles are npm-installation dependencies";
const readmePath = join(import.meta.dirname, "..", "README.md");
const readme = readFileSync(readmePath, "utf8");
const start = readme.indexOf(README_START);
const end = readme.indexOf(README_END, start);
if (start < 0 || end < 0) {
  console.error("README.md: official bundle section markers were not found");
  process.exit(2);
}
const templateBundles = [];
for (const bundles of Object.values(profileTemplates)) {
  for (const bundle of bundles) {
    if (!templateBundles.includes(bundle)) templateBundles.push(bundle);
  }
}
const lines = [
  README_START +
    " (upstream `PROFILE_TEMPLATES`, read through `dsh.profileMeta`):",
  ...templateBundles.map((bundle) => `  - \`${bundle}\``),
  ...(catalog.profileTemplates["cua-mcp"]
    ? [
        "    The `cua-mcp` profile template is included in the catalog, but its Computer Use provider targets macOS and Windows; on Linux the profile starts without a provider.",
      ]
    : []),
  "- **optional bundles** (upstream `OPTIONAL_BUNDLES`, shipped switched off):",
  ...catalog.optional.map((bundle) => `  - \`${bundle}\``),
  "- **on-demand official bundles** (not installation dependencies; the pinned dsh source builds each bundle as a separate Nix package and the profile links that package root, provider binaries included — no npm fetch, version pin, lockfile, or store hash is maintained):",
  ...catalog.onDemand.map((bundle) => `  - \`${bundle}\``),
];
writeFileSync(
  readmePath,
  readme.slice(0, start) + lines.join("\n") + "\n\n" + readme.slice(end),
);
