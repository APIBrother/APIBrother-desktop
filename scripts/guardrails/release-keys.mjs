// Guardrail: the desktop publisher owns only brocode-desktop-* objects.
// The R2 bucket root behind dl.apibrother.com is shared with the CLI installers, whose scripts
// (brocode/scripts/install.sh, install.ps1, check-r2-release.sh) read SHA256SUMS, latest.json,
// install.sh and install.ps1. A desktop publish that wrote one of those keys would break every new
// CLI install ("SHA256SUMS has no entry"). `scripts/publish-desktop.sh` must keep its checksums in
// brocode-desktop-latest.json and never put a CLI key.
// Runs on Bun or Node >= 18. Usage: node scripts/guardrails/release-keys.mjs
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(fileURLToPath(new URL("../..", import.meta.url)));
const SCRIPT = "scripts/publish-desktop.sh";
// Object names the CLI owns at the bucket root.
const RESERVED = new Set(["SHA256SUMS", "latest.json", "install.sh", "install.ps1"]);

const full = join(root, SCRIPT);
if (!existsSync(full)) {
  console.error(`  ERROR  ${SCRIPT} is missing: has the desktop publisher moved?`);
  process.exit(1);
}

let puts = 0;
let found = 0;
const lines = readFileSync(full, "utf8").split(/\r?\n/);
for (let i = 0; i < lines.length; i++) {
  const line = lines[i];
  if (/^\s*#/.test(line)) continue;
  // The script uploads through `put <key> <file>`; its arguments are a literal or a variable.
  const put = /^\s*put\s+(?:"([^"]*)"|'([^']*)'|(\S+))/.exec(line);
  if (!put) continue;
  puts++;
  const key = put[1] ?? put[2] ?? put[3];
  if (RESERVED.has(key)) {
    console.error(`  ERROR  ${SCRIPT}:${i + 1}  desktop publish may not write the CLI's ${key}: ${line.trim()}`);
    found++;
  }
}

if (puts === 0) {
  console.error(`  ERROR  ${SCRIPT} has no put calls: has the publisher changed shape?`);
  found++;
}

console.log(`release keys: puts: ${puts}, reserved: ${[...RESERVED].join(", ")}, errors: ${found}`);
if (found > 0) process.exit(1);
