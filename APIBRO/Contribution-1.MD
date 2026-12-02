# Contribution 1 — Brocode Desktop: fork, branding, distribution

Date: 2026-12-02. This file records only what this contribution knows from doing the work.
Other agents' notes and `.MD` files are deliberately not summarised here.

## Repo and product

- `meeyao/brocode-desktop` is a fork of `anomalyco/opencode-rune` (MIT), branch `dev`.
- Brand: **Brocode**, company **API Brother**; companion CLI is `leoleenus/brocode`
  (`brocode-cli`). The desktop is the native Rune client; it talks to `brocode serve`
  (or any OpenCode-compatible server) over the v2 `/api` protocol.
- Rune itself is a git dependency pinned to a `dev` rev in the root `Cargo.toml`;
  `rust-toolchain.toml` pins Rust 1.99.1.
- The repo has no automated tests by policy. Verify changes by building and running
  (`--snap`, `--tree`, `--script`, `--fixture`, stories), plus `scripts/arch-check.sh`.

## Build and run

```sh
# fast loop (no Office previews, no storybook, hot Luau plugins)
scripts/dev-fast.sh
# or
cargo build --profile dev-fast -p brocode-desktop --no-default-features --features knobs
```

- Binary: `target/dev-fast/brocode-desktop` (Windows: `brocode-desktop.exe`).
- CI uses `release-thin` (thin LTO), Windows/Linux with `--no-default-features
  --features knobs`, macOS with default features.
- Linux needs `libxkbcommon`, `wayland`, `libdbus-1`, `libudev`, ALSA, X11/XCB,
  fontconfig, clang/cmake/pkg-config/nasm (the CI workflow installs them).
- Built-in plugins are Luau compiled at build time (`plugins/*`), so any plugin or
  plugin-locale edit needs a rebuild.
- macOS `.app` is produced by `apps/desktop/scripts/build-app.sh` (ad-hoc signed);
  it needs `OPENCODE_RUNE_VERSION`, `OPENCODE_RUNE_BUILD_CHANNEL`, and takes
  `OPENCODE_RUNE_TARGET`, `OPENCODE_RUNE_PROFILE`, `OPENCODE_RUNE_ICON`,
  `OPENCODE_RUNE_BUNDLE_CLI`. The x64 target needs `nasm`.
- `OPENCODE_RUNE_*` environment names are retained on purpose; they are build inputs,
  not branding.

## Branding map (what this contribution changed)

- Identity: `crates/win-install/src/product.rs` — `EXE = brocode-desktop.exe`,
  `PUBLISHER = API Brother`, `HOMEPAGE = https://apibrother.com`,
  `FAMILY = com.apibrother.brocode`, `default_name() = "Brocode"`, scheme default
  `brocode`. Window title comes from the same product (`boot.rs::window_title`).
- App id `com.apibrother.brocode`; deep links `brocode://`.
- Folders: `apps/desktop/src/workspace/system/dirs.rs` — `APP_ID = brocode`,
  debug `brocode.debug`, macOS logs `brocode`, update cache bundle
  `com.apibrother.brocode`. Paths: `~/.config/brocode`, `~/.local/share/brocode`;
  state `~/.local/state/brocode` is also where `brocode serve --service` registers.
- Icons: `apps/desktop/assets/icon/icon-1024.png`, `icon.ico`, `icon.icns`
  (regenerated from the PNG), `assets/icon/art-512.png`.
- New-session wordmark: `features/egg/src/view.rs` draws a 204×42 seven-letter
  "brocode" block logo; pin board `features/egg/src/pins/mod.rs` is a generated
  68×14 grid; `features/egg/src/draw.rs` carries the same rects for the GPU layer;
  `features/egg/src/lodger/mod.rs` constants were shifted with the final "e"
  (`W = 204`, HOLE/REST/PIN_SLOT/HOME, `LETTER_CX` seven entries, `poses` arrays
  seven). Settings › About has its own wordmark in
  `features/settings/src/pages/about.rs` (`TARGET [6,7,0,4,0,5,2]`, LETTERS now
  include b/r, 204×42 grid).
- Copy: `crates/opencode-i18n/locales/{rune,official,fill}` and
  `plugins/*/locales` — `OpenCode` → `Brocode`, `Anomaly Innovations` →
  `API Brother`, commands `brocode pair/serve`; the 63 plugin locale sets were
  rebuilt because they are embedded at compile time.
- Links: Help menu (`apps/desktop/src/shell/menus/{menubar,app_menu}.rs`) now points
  Documentation/feedback/bugs at `github.com/meeyao/brocode-desktop` (issues/new);
  the OpenCode Discord item was removed. `features/settings` docs/feedback links point
  at the repo or `apibrother.com`; About credits link to this repo and the Anomaly
  brush/trademark rows were removed; footer is `© API Brother`.
- Providers: `features/connect/src/catalog.rs` filters `opencode*` integrations,
  providers and models out of the client, so OpenCode Console/Go/Zen never render.
  The default theme name is `Brocode` (`crates/opencode-ui/src/themes.rs`).
- What's New: `plugins/updater/whatsnew.luau` no longer fetches
  `opencode.ai/changelog.json` (`CHANGELOG_URL = ""` + a disabled guard).

### Intentionally retained OpenCode identifiers (not user-visible)

`opencode.json` config filename, Basic-auth username `opencode`, `OPENCODE_*` env
vars, the `X-OpenCode-Capabilities` header and `x-opencode-ticket` ticket, the CEF
engine bundle name `OpenCode Browser Engine`, official-app discovery paths in
`cli.rs`, and the MIT copyright in `LICENSE`/`THIRD_PARTY_NOTICES.md`. Renaming the
protocol ones breaks the server; the licence one is required.

## Server discovery and first-run key

- `crates/opencode-kit/src/local_service.rs` reads `service.json` from
  `<state>/brocode` first, then `<state>/opencode`, then the config-dir equivalents.
- Sidecar: `apps/desktop/src/workspace/servers/sidecar/service.rs`
  (`fallback_file` → `<state>/brocode/service.json`) and `sidecar/mod.rs`
  (`registration_file`); it starts `<cli> serve --service`.
- CLI discovery (`sidecar/cli.rs`) prefers `brocode`/`brocode.exe` on PATH and in
  `~/.local/bin`, `~/.brocode/bin`, Homebrew, `/usr/local/bin`, `/usr/bin`, then
  falls back to `opencode`; the error text names brocode.
- Auth is Basic `opencode:<password>` (server-side username is still `opencode`);
  health is `GET /api/info`.
- First-run key prompt: `features/connect/src/lib.rs::maybe_brand_prompt` is called
  from `apps/desktop/src/workspace/lifecycle/jobs.rs::poll_server_jobs` when the
  window can write. It syncs the integration catalog once, and if the server lists
  `brocode` with no connection and a key/env method, opens the Connect dialog on
  `brocode` once per run, never over another modal. Logs
  `brocode: no API Brother key on the server; opening the connect prompt`.
- Verified with isolated `XDG_STATE_HOME`/`XDG_CONFIG_HOME`/`XDG_DATA_HOME` against
  `brocode serve --service`: the prompt opens; with a stored credential it does not.

## CI and distribution

- Workflow: `.github/workflows/brocode-build.yml` (introduced here, since extended
  by other agents with a Linux job and brocode-CLI bundling). Jobs:
  `windows` (knobs, release-thin, zip), `macos` (arm64 + x64 on one runner,
  release-thin, `sips`/`iconutil` icon, `nasm`, `build-app.sh`, `ditto` zips),
  `linux` (added later), `publish`.
- `publish` (introduced here) downloads the artifacts, assembles the downloads and
  calls `scripts/publish-desktop.sh` with `CLOUDFLARE_API_TOKEN` (repo secret) and
  `CLOUDFLARE_ACCOUNT_ID`. The script was extended later with `--version`,
  `--require` and the Linux tarball.
- Cloudflare: account `20b0a3b3121624c5e42cbab0910872ba`, zone `apibrother.com`,
  R2 bucket `brocode`, DNS `dl` is a proxied CNAME to `public.r2.dev`.
  Uploading goes through the Cloudflare API
  (`/accounts/<id>/r2/buckets/brocode/objects/<key>`), no S3 keys.
- The token is scoped to R2 bucket item read/write and stored only as the
  `CLOUDFLARE_API_TOKEN` GitHub secret. Never commit its value.
- Desktop downloads (unsigned, ad-hoc):
  - `https://dl.apibrother.com/brocode-desktop-win-x64.exe`
  - `https://dl.apibrother.com/brocode-desktop-darwin-arm64.zip`
  - `https://dl.apibrother.com/brocode-desktop-darwin-x64.zip`
  - `https://dl.apibrother.com/brocode-desktop-latest.json` (version, builtAt,
    files: platform/name/bytes/sha256)
- Existing CLI files in the bucket (`install.sh`, `install.ps1`, `latest.json`,
  `brocode-*-<arch>`, `SHA256SUMS`) were left untouched by this work.
- Validation: run `45911696040` was green end-to-end, including the 30-second
  publish job; the publish script was also run locally. The manifest observed live
  at `0.0.0-dev-13` after later agent builds.
- macOS copies are ad-hoc signed, not notarized: Gatekeeper needs right-click →
  Open or `xattr -dr com.apple.quarantine Brocode.app`. Windows shows SmartScreen.

## Contributing commits from this contribution

`b7e99f6e` brand the client as Brocode · `9a367155` fix Windows link-arg bin name ·
`18f107ff` unsigned Windows/macOS workflow · `a994cfe0` sequential macOS + sips icns ·
`7d171715` nasm · `ad5f3227` start brocode service + key prompt ·
`2b5de3ee` remove OpenCode links/names · `2761694c` brocode commands/UTM ·
`2ba2ef0d` plugin locales · `3cc365ce` last fixture/proxy · `f6335e61` publish to
dl.apibrother.com.

## Risks and open items

- Unsigned/not notarized builds; no auto-update feed for the desktop.
- No MSI/DMG/AppImage packaging beyond the zips/exe produced by CI.
- `install.sh`/`install.ps1` install the CLI, not the desktop (as of this writing).
- The browser pane fetches Anomaly's CEF bundle (`OpenCode Browser Engine`) at
  runtime; it is a third-party artifact and was not renamed.
- Rebase this fork on upstream `dev` regularly; `OPENCODE_RUNE_*` build env names
  and protocol identifiers are intentional.
- `target/` grows to multi-GB; macOS CI can take ~50 minutes; Linux/macOS runners
  may queue.
