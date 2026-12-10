# Releasing Brocode

## Where builds go

[dl.apibrother.com](https://dl.apibrother.com) — our own R2 bucket (`brocode`), the same host the
CLI publishes to. There is no upstream release service, no GitHub release and no signing identity:
desktop builds are **unsigned** (macOS ad-hoc), and the app has **no updater feed** yet.

`.github/workflows/brocode-build.yml` builds and publishes, and nothing else does:

```
dispatch brocode-build.yml on dev  ->  Windows, Linux, macOS build on hosted runners  ->  staged,
verified publish to dl.apibrother.com with brocode-desktop-latest.json last
```

A push, a tag or a pull request publishes nothing. The dispatch is the release.

## What a release does

`brocode-build.yml` (`workflow_dispatch`, `ref` empty = the dispatched `dev` commit):

- **Builds** Windows x64, Linux x64 and macOS arm64/x64 on `*-latest` hosted runners. (This repo is
  public, so hosted minutes are free; nothing runs on a self-hosted runner.) Each artifact bundles
  the brocode CLI from `https://dl.apibrother.com/latest.json`, checked against the manifest's
  SHA-256 (`scripts/fetch-brocode-cli.sh`): Windows ships the per-user setup
  (`brocode-desktop-win-x64.exe`) with `brocode-cli.exe` inside; Linux is a tarball of the app and
  the CLI; macOS is a `Brocode.app` zip with the CLI in `Contents/Resources`.
- **Skips macOS alone** while the CLI manifest has no `brocode-darwin-arm64` /
  `brocode-darwin-x64`: the job warns and does not fail the release.
- **Publishes** only on `dev`, and only when Windows and Linux built, by running
  `scripts/publish-desktop.sh --version 0.0.0-dev-<run> --require windows-x64 pub` (pinned
  `WRANGLER_VERSION`). That script stages every file whose bytes changed under
  `staging/desktop/<version>/<run>/`, downloads each one again and re-hashes it, then promotes the
  verified bytes to the bucket root and writes `brocode-desktop-latest.json` **last**; it then
  checks every file the manifest names answers 200. There is no root `SHA256SUMS`: that key belongs
  to the CLI installers, and the manifest already carries every SHA-256. A run that fails before
  the promote changes nothing a customer downloads; once the promote starts, the window below
  applies.
- **Carries the platforms it did not rebuild** into the manifest: a macOS entry the live manifest
  already has is downloaded from the root, re-hashed against that manifest, and kept, so a failed
  macOS job never drops macOS. A platform neither this build nor the live manifest has is omitted,
  with a warning.
- **The promote is not atomic**: objects are replaced one at a time and the manifest last. For the
  seconds a promote takes, a reader of the old manifest can fetch a binary that was just replaced
  and see a hash mismatch. The desktop's CLI sidecar comes from the CLI's own `latest.json`, not
  this manifest, so installs are unaffected.

A file whose bytes did not change is not uploaded again. Staging objects stay in the bucket after
a successful publish (harmless, and the only way to re-check what ran); delete
`staging/desktop/<version>/` once you are happy with the release.

## First run (once, by the integrator)

1. The R2 bucket `brocode` exists and `dl.apibrother.com` is attached to it as the public custom
   domain (the CLI already uses this; desktop objects sit beside `latest.json`).
2. Repository secrets on `APIBrother/APIBrother-desktop`:
   - `CLOUDFLARE_API_TOKEN` — an API token with **Account → Workers R2 Storage → Edit**.
   - `CLOUDFLARE_ACCOUNT_ID` — the account that owns the bucket.
   Nothing else is needed: no Apple, Azure or GitHub release credentials.
3. `https://dl.apibrother.com/latest.json` (the CLI manifest) exists, so the builds can bundle the
   CLI. macOS builds wait for the first CLI release that lists `brocode-darwin-arm64` and
   `brocode-darwin-x64`.
4. Dispatch the first release and watch it:

   ```sh
   gh workflow run brocode-build.yml -R APIBrother/APIBrother-desktop --ref dev
   gh run watch -R APIBrother/APIBrother-desktop
   ```

5. Check the result by reading the public files, never the job log alone:

   ```sh
   curl -fsSL https://dl.apibrother.com/brocode-desktop-latest.json | jq .
   curl -fsSL -o /tmp/brocode-desktop-linux-x64.tar.gz https://dl.apibrother.com/brocode-desktop-linux-x64.tar.gz
   sha256sum /tmp/brocode-desktop-linux-x64.tar.gz   # equals the manifest's linux-x64 sha256
   ```

## Unsigned builds and updates

- **Windows:** SmartScreen shows "unknown publisher" until Brocode has an Authenticode identity;
  the user chooses *More info → Run anyway*.
- **macOS:** the app is ad-hoc signed, not notarized: right-click → *Open*, or
  `xattr -dr com.apple.quarantine Brocode.app`.
- **No update feed.** `features/updater` is off in release builds (`DEFAULT_SERVICE_URL` is empty,
  `EXPECTED_PUBLISHER` and the macOS `EXPECTED_SIGNING_TEAM` are empty so nothing verifies) and
  Settings' update action opens the download page. Publish a feed only after Brocode has its own
  signing identity and an app-identity check (`MASTER_TODO` MT-46).

## Pull requests

`.github/workflows/ci.yml` runs `scripts/guardrails.sh` on every PR to `dev` (hosted runner, no
secrets): crate layers and cycles, file sizes, the no-tests rule, dialog presets, stories/commands/
i18n, plugin props, network trust, the empty update feed and browser-engine source, and the cursor
allowlist. Run the same script locally before pushing.

## Verifying a release candidate

A candidate is judged by the engine gates, not by a test suite: `apps/desktop` has
no `#[test]` functions, so `cargo test -p brocode-desktop` runs its targets and
reports nothing. Record this honestly rather than calling it "all tests pass".

Run, in order, from the candidate worktree:

```bash
bash scripts/arch-check.sh        # crate layers, cycles, file ceilings, App fields
bash scripts/tables-check.sh      # stories, commands, i18n, plugin contract
cargo build --release -p brocode-desktop --no-default-features
```

Then the runtime smoke, which is the only thing that proves the binary boots:

```bash
timeout 40 ./target/release/brocode-desktop --scene demo >"$TMP/scene.log" 2>&1
grep -c 'opencode-rune:' "$TMP/scene.log"   # must be 0
grep -ci panic "$TMP/scene.log"             # must be 0
```

`--scene demo` is expected to sit until the timeout kills it (exit 124); that is
a live window, not a hang. A crash shows as a non-124 exit or a panic line.

## The model catalogue is generated, not typed

The customer gets one model, **DeepSeek V4.1 Flash**, published under the alias
`brocode`. Whatever else the gateway serves is a routing device inside it, not a
product: it must never appear in a picker, label, description or default.

`scripts/models.json` is the checked-in catalogue the app ships with.
`scripts/sync-models.mjs` renders it as the `apibrother` provider block and can
regenerate it from the gateway:

```bash
node scripts/sync-models.mjs --update      # rewrite scripts/models.json from https://ai.apibrother.com/v1/models
node scripts/sync-models.mjs               # print the provider block
node scripts/sync-models.mjs --write ~/.config/opencode/opencode.jsonc
node scripts/sync-models-test.mjs          # one model, and no drift from the gateway
```

The gateway lists the hero id and the devices behind it separately; the script
picks the hero's row, takes its display name, and publishes it only as
`brocode` (the gateway maps `brocode` to `deepseek-v4.1-flash`). The test fails
when the gateway's catalogue and `scripts/models.json` disagree, so a gateway
change opens a one-line diff instead of shipping a stale list. Use
`--offline` only where the network is known to be absent.
