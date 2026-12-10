// Checks that no release build can fetch, install or run another vendor's browser engine.
// `crates/browser-pane/src/source.rs` gives every build its engine source and trust rule
// (`SOURCE`, `TRUST`), defaulting to the per-platform `DEV_SOURCE` / `DEV_TRUST` below. A release
// build must get "" for both, so it offers no browser pane instead of installing a CEF sidecar
// signed by upstream, and starts no engine such a build left on disk: a non-empty DEV_SOURCE or
// DEV_TRUST is allowed only under a `debug_assertions` arm, and SOURCE/TRUST must fall back to "".
// No upstream host or signing identity belongs in the crate, and no workflow may pass the
// build-time overrides. Runs on Bun or Node >= 18. Usage: node scripts/guardrails/engine-source.mjs
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gitLsFiles } from "./rust-scan.mjs";

const root = join(fileURLToPath(new URL("../..", import.meta.url)));

// An upstream release host or the identity its archives are signed with.
const UPSTREAM = /anoma\.ly|Anomaly Innovations|5NZ4Q7NXJ4/;
// A per-platform default, and the build-time const it feeds.
const DEV = /^\s*(?:pub(?:\([^)]*\))?\s+)?const (DEV_SOURCE|DEV_TRUST): &str = "([^"]*)";/;
const FALLBACK = /^\s*(?:pub(?:\([^)]*\))?\s+)?const (SOURCE|TRUST)\b/;
// `option_env!(..).unwrap_or("<value>")`: a release build compiled with the variable unset gets <value>.
const UNWRAP_OR = /option_env!\([^)]*\)\s*\.unwrap_or(?:_else)?\([^"]*"([^"]*)"/;
// The build-time overrides are `option_env!`, so a release build compiled with one set fetches an
// engine again. No workflow may pass either.
const WORKFLOWS = [".github/workflows/brocode-build.yml", ".github/workflows/opencode-rune-linux-build.yml"];
const WORKFLOW_ENV = /\bOPENCODE_BROWSER_ENGINE_(SOURCE|TRUST)\b/;

const files = gitLsFiles(root, "crates/browser-pane/*.rs");
let arms = 0;
let found = 0;

for (const f of files) {
  const full = join(root, f);
  if (!existsSync(full)) continue;
  const lines = readFileSync(full, "utf8").split(/\r?\n/);
  let cfg = "";
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const where = `${f}:${i + 1}`;
    if (/^\s*#\[cfg\(/.test(line)) cfg = line.trim();
    const dev = DEV.exec(line);
    if (dev) {
      arms++;
      const [, name, value] = dev;
      const debugArm = /debug_assertions/.test(cfg) && !/not\s*\(\s*debug_assertions\s*\)/.test(cfg);
      if (value !== "" && !debugArm) {
        console.error(`  ERROR  ${where}  ${name} is "${value}" under ${cfg || "<no #[cfg]>"}: a non-empty engine source or trust rule needs a debug_assertions arm, found ${line.trim()}`);
        found++;
      }
      cfg = "";
    } else if (FALLBACK.test(line)) {
      // The const may span lines; join the statement so its fallback is visible.
      let stmt = line;
      for (let k = i + 1; !stmt.includes(";") && k < lines.length && k < i + 6; k++) stmt += ` ${lines[k]}`;
      const unwrap = UNWRAP_OR.exec(stmt);
      const arm = /None\s*=>\s*"([^"]*)"/.exec(stmt);
      const fallback = /None\s*=>\s*(DEV_SOURCE|DEV_TRUST)\b/.exec(stmt);
      const literal = /^\s*(?:pub(?:\([^)]*\))?\s+)?const (?:SOURCE|TRUST)\b[^=]*=\s*"([^"]*)";/.exec(line);
      const value = unwrap?.[1] ?? arm?.[1] ?? literal?.[1];
      if (value !== undefined && value !== "") {
        console.error(`  ERROR  ${where}  SOURCE/TRUST falls back to "${value}" when built without OPENCODE_BROWSER_ENGINE_*; a release build must fall back to "": ${line.trim()}`);
        found++;
      } else if (value === undefined && !fallback) {
        console.error(`  ERROR  ${where}  cannot read the SOURCE/TRUST fallback: ${line.trim()}`);
        found++;
      }
      cfg = "";
    } else if (!/^\s*(?:#\[|\/\/)/.test(line)) {
      cfg = "";
    }
    if (UPSTREAM.test(line)) {
      console.error(`  ERROR  ${where}  no upstream host or signing identity belongs in the browser pane: ${line.trim().replace(/\s+/g, " ")}`);
      found++;
    }
  }
}

for (const f of WORKFLOWS) {
  const full = join(root, f);
  if (!existsSync(full)) {
    console.error(`  ERROR  ${f} is missing: has the release workflow moved?`);
    found++;
    continue;
  }
  const lines = readFileSync(full, "utf8").split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    if (/^\s*#/.test(lines[i]) || !WORKFLOW_ENV.test(lines[i])) continue;
    console.error(`  ERROR  ${f}:${i + 1}  no build may set an engine source or trust rule: ${lines[i].trim()}`);
    found++;
  }
}

if (arms === 0) {
  console.error("  ERROR  no DEV_SOURCE/DEV_TRUST arms under crates/browser-pane: has source.rs moved?");
  found++;
}

console.log(`engine source: arms: ${arms}, errors: ${found}`);
if (found > 0) process.exit(1);
