# shellcheck shell=bash
# Shared helpers for the release scripts. Sourced, never executed.
#
# .github/release/ holds the helper actions the desktop workflows share: upload a folder with a
# SHA-256 checksum, download and verify it, and the pull-request naming plan. The release itself
# publishes unsigned to our own R2 (docs/releasing.md) and holds no signing credential. A job that
# treats an artifact as data never builds, installs dependencies, or executes its contents.

set -euo pipefail

die() {
  echo "::error::$*" >&2
  exit 1
}

sha256() {
  if command -v sha256sum > /dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# Windows runners pass D:\a\_temp style paths; Git Bash tools want /d/a/_temp.
posix() {
  if command -v cygpath > /dev/null; then cygpath -u "$1"; else printf '%s' "$1"; fi
}
