// Checks that no release build can fetch, install or run another vendor's browser engine.
// `crates/browser-pane/src/source.rs` gives every build its engine source and trust rule
// (`SOURCE`, `TRUST`), defaulting to the per-platform `DEV_SOURCE` / `DEV_TRUST` below. Both stay
// empty until Brocode publishes an engine of its own: a release build then offers no browser pane
// instead of installing a CEF sidecar signed by upstream, and starts no engine such a build left
// on disk. The one non-empty source allowed is a development build's loopback stand-in, with the
// one trust rule that source needs. No upstream host or signing identity belongs in the crate.
// Runs on Bun or Node >= 18. Usage: node scripts/guardrails/engine-source.mjs
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gitLsFiles } from "./rust-scan.mjs";

const root = join(fileURLToPath(new URL("../..", import.meta.url)));

// A development build's Windows stand-in (`apps/browser-engine/scripts/serve.ts`) and its rule.
const SOURCES = new Set(["", "http://127.0.0.1:47981/index.json"]);
const TRUSTS = new Set(["", "local"]);
// An upstream release host or the identity its archives are signed with.
const UPSTREAM = /anoma\.ly|Anomaly Innovations|5NZ4Q7NXJ4/;
const SOURCE = /^\s*const DEV_SOURCE: &str = "([^"]*)";/;
const TRUST = /^\s*const DEV_TRUST: &str = "([^"]*)";/;

const files = gitLsFiles(root, "crates/browser-pane/*.rs");
let arms = 0;
let found = 0;

for (const f of files) {
  const full = join(root, f);
  if (!existsSync(full)) continue;
  const lines = readFileSync(full, "utf8").split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const where = `${f}:${i + 1}`;
    const source = SOURCE.exec(line);
    const trust = TRUST.exec(line);
    if (source || trust) {
      arms++;
      const [allowed, what] = source ? [SOURCES, "DEV_SOURCE"] : [TRUSTS, "DEV_TRUST"];
      if (!allowed.has((source ?? trust)[1])) {
        console.error(`  ERROR  ${where}  ${what} must be empty until Brocode publishes its own engine, found "${(source ?? trust)[1]}": ${line.trim()}`);
        found++;
      }
    } else if (/^\s*const (DEV_SOURCE|DEV_TRUST)\b/.test(line)) {
      console.error(`  ERROR  ${where}  cannot read this engine source as a string literal: ${line.trim()}`);
      found++;
    }
    if (UPSTREAM.test(line)) {
      console.error(`  ERROR  ${where}  no upstream host or signing identity belongs in the browser pane: ${line.trim().replace(/\s+/g, " ")}`);
      found++;
    }
  }
}

if (arms === 0) {
  console.error("  ERROR  no DEV_SOURCE/DEV_TRUST arms under crates/browser-pane: has source.rs moved?");
  found++;
}

console.log(`engine source: arms: ${arms}, errors: ${found}`);
if (found > 0) process.exit(1);
