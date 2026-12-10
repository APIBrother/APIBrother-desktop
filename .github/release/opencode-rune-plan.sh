#!/usr/bin/env bash
# opencode-rune-plan.sh: decides what .github/workflows/release.yml builds and publishes, from the
# event, the ref, and the repository's tags alone.
#
#   dev     the schedule (or a dispatch from dev): 0.0.0-dev-<run + 400> on the release
#           service's dev channel, then tagged v0.0.0-dev-<run + 400> with a GitHub release of the
#           same files. Every release contains the full desktop matrix. A scheduled run builds
#           nothing when dev hasn't changed an app file since the last successful run.
#   check   a dispatch from dev: builds, signs and verifies all desktop targets, published
#           nowhere. Its last job pushes and deletes a throwaway v0.0.0-test-<run> tag to prove it
#           can tag.
#   engine  accepted for compatibility and builds nothing: this fork publishes no browser engine.
#
# A run releases the commit it runs on: SHA (the checked-out commit) must be GITHUB_SHA, so every
# job checks out github.sha.
#
# There is no stable channel: dev is the only desktop channel.
#
# Environment: EVENT, REF_NAME, CHANNEL, SHA, GITHUB_SHA, GITHUB_RUN_NUMBER,
# GITHUB_RUN_ID, GITHUB_REPOSITORY, GH_TOKEN.
. "$(dirname "$0")/lib.sh"

[ -n "$SHA" ] && [ "$SHA" = "${GITHUB_SHA:-}" ] || die "The checked-out commit $SHA is not this run's commit ${GITHUB_SHA:-}."
[ "$REF_NAME" = dev ] || die "Releases run from dev, not $REF_NAME."

release_dir=$(cd "$(dirname "$0")" && pwd)
build_desktop=true
tag=""
# Renaming the workflow to release.yml (2026-11-12) restarted its run numbers at 1, after
# opencode-rune-release.yml had reached 386. Continue past them, so no two builds share a version.
number=$((GITHUB_RUN_NUMBER + 400))

case "$CHANNEL" in
  dev)
    release_channel=dev release_version="0.0.0-dev-$number"
    tag="v$release_version"
    notes="https://github.com/$GITHUB_REPOSITORY/releases/tag/$tag"
    ;;
  check)
    release_channel=dev release_version="0.0.0-dev-$number"
    tag="v0.0.0-test-$number"
    notes="https://github.com/$GITHUB_REPOSITORY/commit/$SHA"
    ;;
  engine)
    [ "$EVENT" = workflow_dispatch ] || die "Engine-only releases are dispatched from dev."
    build_desktop=false
    release_channel=stable release_version=""
    notes="https://github.com/$GITHUB_REPOSITORY/commit/$SHA"
    ;;
  *) die "Unknown channel $CHANNEL." ;;
esac

# Engine version from checked-out repository data (apps/browser-engine/Cargo.lock + installer.rs).
[ -f apps/browser-engine/Cargo.lock ] || die "Missing apps/browser-engine/Cargo.lock."
[ -f crates/browser-pane/src/installer.rs ] || die "Missing crates/browser-pane/src/installer.rs."
cef_build=$(grep -A1 '^name = "cef-dll-sys"$' apps/browser-engine/Cargo.lock |
  sed -n 's/^version = "[^"]*+\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)"$/\1/p')
engine_revision=$(sed -n 's/^pub const ENGINE_REVISION: u32 = \([0-9][0-9]*\);$/\1/p' crates/browser-pane/src/installer.rs)
[[ "$cef_build" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Could not parse CEF build from apps/browser-engine/Cargo.lock (got '$cef_build')."
[[ "$engine_revision" =~ ^[0-9]+$ ]] || die "Could not parse ENGINE_REVISION from crates/browser-pane/src/installer.rs (got '$engine_revision')."
engine_version="$cef_build.$engine_revision"
engine_release_version="$cef_build-$engine_revision"

# Only full-matrix runs from this workflow generation can serve as the comparison base.
reason=""
if [ "$EVENT" = schedule ] && [ "$CHANNEL" = dev ]; then
  prefix="dev: full desktop matrix"
  last=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/release.yml/runs?branch=dev&status=success&per_page=100" \
    --jq "[.workflow_runs[] | select(.id != $GITHUB_RUN_ID and (.display_title | startswith(\"$prefix\")))][0].head_sha // empty" || true)
  if [ "$last" = "$SHA" ]; then
    reason="dev is still at ${SHA:0:9}."
  elif [ -n "$last" ]; then
    files=$(gh api "repos/$GITHUB_REPOSITORY/compare/$last...$SHA" --jq '.files[]?.filename' || true)
    count=$(grep -c . <<< "$files" || true)
    app='^(apps/desktop/|apps/installer/|apps/browser-engine/|crates/|features/|vendor/|plugins/|Cargo\.toml$|Cargo\.lock$|rust-toolchain\.toml$|\.cargo/|\.github/workflows/release\.yml$|\.github/release/)'
    # The compare API lists at most 300 files: more is a change worth a build.
    if [ "$count" -gt 0 ] && [ "$count" -lt 300 ] && ! grep -Eq "$app" <<< "$files"; then
      reason="no app or browser-engine file changed between ${last:0:9} and ${SHA:0:9}."
    fi
  fi
  [ -z "$reason" ] || build_desktop=false
fi

# This fork ships no browser engine: no channel builds or publishes one, and desktop builds need
# no index, hash or network beyond the release service.
build_engine=false
linux_x64_sha256=""
linux_arm64_sha256=""

{
  echo "channel=$CHANNEL"
  echo "service=https://anoma.ly/release"
  echo "tag=$tag"
  echo "notes-url=$notes"
  echo "release-channel=$release_channel"
  echo "release-version=$release_version"
  echo "build-desktop=$build_desktop"
  echo "engine-version=$engine_version"
  echo "engine-release-version=$engine_release_version"
  echo "build-engine=$build_engine"
  echo "linux-x64-sha256=$linux_x64_sha256"
  echo "linux-arm64-sha256=$linux_arm64_sha256"
} >> "$GITHUB_OUTPUT"
if [ "$CHANNEL" = engine ]; then
  echo "Browser engine releases are disabled in this fork: nothing to build for $engine_release_version." >> "$GITHUB_STEP_SUMMARY"
elif [ "$build_desktop" = false ]; then
  echo "Nothing to build: $reason" >> "$GITHUB_STEP_SUMMARY"
else
  echo "Planned Brocode ($CHANNEL): $release_channel $release_version${tag:+ ($tag)}, every platform at $SHA." >> "$GITHUB_STEP_SUMMARY"
fi
