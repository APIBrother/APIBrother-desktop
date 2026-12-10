// Checks that no release build can be sent to another vendor's update feed. `features/updater`
// has one release feed, `protocol.rs` `DEFAULT_SERVICE_URL`, and every platform builds its
// manifest URL from it and nothing else, so it stays empty until Brocode publishes a feed of its
// own: a non-empty value turns the updater back on for release builds. No `anoma.ly` URL belongs
// in the updater either, comment or code; the one exception is `windows::EXPECTED_PUBLISHER`, the
// certificate subject a download's signer is compared with, never a URL the app fetches.
// Runs on Bun or Node >= 18. Usage: node scripts/guardrails/update-feed.mjs
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gitLsFiles } from "./rust-scan.mjs";

const root = join(fileURLToPath(new URL("../..", import.meta.url)));

// The signing identity the Windows updater checks a download against. A certificate's subject
// name, not a destination: the updater never requests it. Matched by its identifier, so rewording
// or reformatting the const keeps it the one exception instead of turning it into a violation.
const PUBLISHER = /^\s*(?:pub(?:\([^)]*\))?\s+)?const\s+EXPECTED_PUBLISHER\b/;
// The release feed every release build follows.
const FEED = /pub const DEFAULT_SERVICE_URL: &str = "([^"]*)";/;

const files = gitLsFiles(root, "features/updater/*.rs");
let feeds = 0;
let found = 0;

for (const f of files) {
  const full = join(root, f);
  if (!existsSync(full)) continue;
  const lines = readFileSync(full, "utf8").split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const where = `${f}:${i + 1}`;
    const feed = FEED.exec(line);
    if (feed) {
      feeds++;
      if (feed[1] !== "") {
        console.error(`  ERROR  ${where}  DEFAULT_SERVICE_URL must stay empty until Brocode publishes its own feed, found "${feed[1]}": ${line.trim().replace(/\s+/g, " ")}`);
        found++;
      }
    }
    if (!line.includes("anoma.ly") || PUBLISHER.test(line)) continue;
    console.error(`  ERROR  ${where}  no anoma.ly URL belongs in the updater, and a certificate identity is the only exception: ${line.trim().replace(/\s+/g, " ")}`);
    found++;
  }
}

if (feeds !== 1) {
  console.error(`  ERROR  expected one DEFAULT_SERVICE_URL const under features/updater, found ${feeds}`);
  found++;
}

console.log(`update feed: errors: ${found}`);
if (found > 0) process.exit(1);
