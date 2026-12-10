#!/usr/bin/env bash
# opencode-rune-check-engine.sh: validates the published browser engine index at
# https://anoma.ly/release/opencode-rune/browser-engine/stable.json.
#
# Modes:
#   --plan-state --version <cef-rev>
#       Prints `complete=true|false`, `linux_x64_sha256=<64-hex or empty>`, and
#       `linux_arm64_sha256=<64-hex or empty>`. Fails hard on network, HTTP, or
#       JSON schema errors.
#   --assert-not-complete --version <cef-rev>
#       Fails if <cef-rev> already has all six targets in the live index
#       (refuses overwriting a complete engine version with new archive hashes).
#   --assert-published --version <cef-rev> --linux-x64-sha256 <64-hex>
#       --linux-arm64-sha256 <64-hex> [--source-rs <path>]
#       With --source-rs: asserts source.rs configures no browser engine source
#       or trust rule (release builds install and run no engine) and touches no
#       network. Without it: verifies the live index serves <cef-rev> exactly,
#       all six targets are present and reachable (HEAD HTTP 200 + matching
#       Content-Length), and the linux-x64 and linux-arm64 sha256 values match
#       the pins.
#
# Testing only: --index-url http://127.0.0.1:<port>/... overrides the hardcoded
# URL strictly for loopback fixtures; release.yml never passes --index-url.
. "$(dirname "$0")/lib.sh"

readonly DEFAULT_INDEX_URL="https://anoma.ly/release/opencode-rune/browser-engine/stable.json"
readonly ENGINE_TARGETS=(windows-x64 windows-arm64 macos-arm64 macos-x64 linux-x64 linux-arm64)

mode=""
version=""
linux_x64_sha256=""
linux_x64_sha256_set=false
linux_arm64_sha256=""
linux_arm64_sha256_set=false
source_rs=""
index_url="$DEFAULT_INDEX_URL"

while [ $# -gt 0 ]; do
  case "$1" in
    --plan-state | --assert-not-complete | --assert-published)
      [ -z "$mode" ] || die "Specify only one mode."
      mode=$1
      shift
      ;;
    --version)
      [ $# -ge 2 ] || die "--version requires a value."
      version=$2
      shift 2
      ;;
    --linux-x64-sha256 | --linux-sha256)
      [ $# -ge 2 ] || die "$1 requires a value."
      [[ "$2" =~ ^[0-9a-f]{64}$ ]] || die "Invalid $1 '$2' (expected 64 lowercase hex characters)."
      linux_x64_sha256=$2
      linux_x64_sha256_set=true
      shift 2
      ;;
    --linux-arm64-sha256)
      [ $# -ge 2 ] || die "--linux-arm64-sha256 requires a value."
      [[ "$2" =~ ^[0-9a-f]{64}$ ]] || die "Invalid --linux-arm64-sha256 '$2' (expected 64 lowercase hex characters)."
      linux_arm64_sha256=$2
      linux_arm64_sha256_set=true
      shift 2
      ;;
    --source-rs)
      [ $# -ge 2 ] || die "--source-rs requires a value."
      source_rs=$2
      shift 2
      ;;
    --index-url)
      [ $# -ge 2 ] || die "--index-url requires a value."
      case "$2" in
        http://127.0.0.1:*/*) index_url=$2 ;;
        *) die "--index-url only accepts loopback http://127.0.0.1:<port>/... for local fixture tests." ;;
      esac
      shift 2
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

[ -n "$mode" ] || die "Usage: opencode-rune-check-engine.sh --plan-state|--assert-not-complete|--assert-published --version <cef-rev> ..."
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+$ ]] || die "Invalid engine release version '$version' (expected X.Y.Z-R)."
if [ "$mode" = --assert-published ]; then
  [ "$linux_x64_sha256_set" = true ] || die "--assert-published requires --linux-x64-sha256 <64-hex>."
  [ "$linux_arm64_sha256_set" = true ] || die "--assert-published requires --linux-arm64-sha256 <64-hex>."
fi

command -v sed > /dev/null || die "opencode-rune-check-engine.sh needs sed."
command -v awk > /dev/null || die "opencode-rune-check-engine.sh needs awk."
# With --source-rs, --assert-published reads no index at all: neither curl nor jq is needed.
if [ "$mode" != --assert-published ] || [ -z "$source_rs" ]; then
  for cmd in curl jq; do
    command -v "$cmd" > /dev/null || die "opencode-rune-check-engine.sh needs $cmd."
  done
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fetch_index() {
  local out="$work/index.json"
  curl -fsS --retry 3 --connect-timeout 15 --max-time 30 "$index_url" -o "$out" ||
    die "Could not fetch browser engine index $index_url."
  jq -e 'type == "object" and (.release | type == "object") and (.release.version | type == "string") and (.release.targets | type == "object")' "$out" > /dev/null ||
    die "Browser engine index $index_url is not valid release JSON."
  printf '%s' "$out"
}

target_valid() {
  local file=$1 target=$2
  jq -e --arg t "$target" '
    .release.targets[$t] as $entry
    | ($entry | type == "object")
    and ($entry.url | type == "string") and ($entry.url | length > 0)
    and ($entry.size | type == "number") and ($entry.size > 0) and ($entry.size == ($entry.size | floor))
    and ($entry.sha256 | type == "string") and ($entry.sha256 | test("^[0-9a-f]{64}$"))
  ' "$file" > /dev/null
}

index_complete() {
  local file=$1 live_version target
  live_version=$(jq -r '.release.version' "$file")
  [ "$live_version" = "$version" ] || return 1
  for target in "${ENGINE_TARGETS[@]}"; do
    target_valid "$file" "$target" || return 1
  done
  return 0
}

resolve_url() {
  local base=$1 rel=$2 origin dir
  case "$rel" in
    https://* | http://*) printf '%s' "$rel" ;;
    /*)
      origin=$(printf '%s' "$base" | sed -E 's|^([a-zA-Z]+://[^/]+).*|\1|')
      printf '%s%s' "$origin" "$rel"
      ;;
    *)
      dir=${base%/*}
      printf '%s/%s' "$dir" "$rel"
      ;;
  esac
}

# No release build has an engine source: every DEV_SOURCE and DEV_TRUST is "", and the only
# non-empty values are a Windows debug build's loopback stand-in and its `local` rule. An
# upstream index or signing identity in this file means a release build would fetch and run
# another vendor's engine, so it fails here (scripts/guardrails/engine-source.mjs checks the
# same shape on every PR).
check_source_rs() {
  local file=$1
  [ -f "$file" ] || die "Missing source.rs at $file."
  awk \
    -v debug_loopback="http://127.0.0.1:47981/index.json" \
    '
    BEGIN {
      cfg = ""
      in_target = 0
      has_t_win_x64 = 0
      has_t_win_arm64 = 0
      has_t_mac_arm64 = 0
      has_t_mac_x64 = 0
      has_t_linux_x64 = 0
      has_t_linux_arm64 = 0
      sources = 0
      trusts = 0
      err = ""
    }
    {
      line = $0
      sub(/\r$/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "" || line ~ /^\/\//) next
      if (in_target) {
        if (line ~ /"windows-x64"/) has_t_win_x64 = 1
        if (line ~ /"windows-arm64"/) has_t_win_arm64 = 1
        if (line ~ /"macos-arm64"/) has_t_mac_arm64 = 1
        if (line ~ /"macos-x64"/) has_t_mac_x64 = 1
        if (line ~ /"linux-x64"/) has_t_linux_x64 = 1
        if (line ~ /"linux-arm64"/) has_t_linux_arm64 = 1
        if (line ~ /^};$/) in_target = 0
        next
      }
      if (line ~ /^const[[:space:]]+TARGET[[:space:]]*:[[:space:]]*&str[[:space:]]*=/) {
        in_target = 1
        cfg = ""
        next
      }
      if (line ~ /^#\[cfg\(/) {
        cfg = line
        next
      }
      if (line ~ /^(pub(\([^)]*\))?[[:space:]]+)?const[[:space:]]+RELEASE_SOURCE[[:space:]]*:/) {
        err = err "RELEASE_SOURCE names an engine index; release builds ship no engine source\n"
        cfg = ""
        next
      }
      if (line ~ /^(pub(\([^)]*\))?[[:space:]]+)?const[[:space:]]+DEV_(SOURCE|TRUST)[[:space:]]*:[[:space:]]*&str[[:space:]]*=/) {
        name = line
        sub(/^.*const[[:space:]]+/, "", name)
        sub(/[[:space:]]*:.*/, "", name)
        rhs = line
        sub(/^[^=]*=[[:space:]]*/, "", rhs)
        sub(/[[:space:]]*;[[:space:]]*$/, "", rhs)
        if (rhs !~ /^".*"$/) {
          err = err name " under " (cfg == "" ? "<unconditional>" : cfg) " is not a string literal: " rhs "\n"
          cfg = ""
          next
        }
        val = substr(rhs, 2, length(rhs) - 2)
        if (name == "DEV_SOURCE") sources++
        else trusts++
        stand_in = (name == "DEV_SOURCE") ? debug_loopback : "local"
        debug_arm = (cfg ~ /debug_assertions/ && cfg !~ /not[[:space:]]*\([[:space:]]*debug_assertions/)
        if (val != "" && !(debug_arm && val == stand_in)) {
          err = err name " under " (cfg == "" ? "<unconditional>" : cfg) " is \"" val "\"; every release build ships \"\"\n"
        }
        cfg = ""
        next
      }
      if (line !~ /^#\[/) cfg = ""
    }
    END {
      if (sources == 0) err = err "no DEV_SOURCE constants\n"
      if (trusts == 0) err = err "no DEV_TRUST constants\n"
      if (!has_t_win_x64) err = err "TARGET missing windows-x64\n"
      if (!has_t_win_arm64) err = err "TARGET missing windows-arm64\n"
      if (!has_t_mac_arm64) err = err "TARGET missing macos-arm64\n"
      if (!has_t_mac_x64) err = err "TARGET missing macos-x64\n"
      if (!has_t_linux_x64) err = err "TARGET missing linux-x64\n"
      if (!has_t_linux_arm64) err = err "TARGET missing linux-arm64\n"
      if (err != "") {
        printf "%s", err > "/dev/stderr"
        exit 1
      }
    }
    ' "$file" || die "$file configures a browser engine source or trust rule; release builds must leave both empty."
}

case "$mode" in
  --plan-state)
    index_file=$(fetch_index)
    if index_complete "$index_file"; then
      linux_x64_hash=$(jq -r '.release.targets["linux-x64"].sha256' "$index_file")
      linux_arm64_hash=$(jq -r '.release.targets["linux-arm64"].sha256' "$index_file")
      [[ "$linux_x64_hash" =~ ^[0-9a-f]{64}$ ]] || die "Invalid linux-x64 sha256 '$linux_x64_hash' in $index_url."
      [[ "$linux_arm64_hash" =~ ^[0-9a-f]{64}$ ]] || die "Invalid linux-arm64 sha256 '$linux_arm64_hash' in $index_url."
      echo "complete=true"
      echo "linux_x64_sha256=$linux_x64_hash"
      echo "linux_arm64_sha256=$linux_arm64_hash"
    else
      echo "complete=false"
      echo "linux_x64_sha256="
      echo "linux_arm64_sha256="
    fi
    ;;

  --assert-not-complete)
    index_file=$(fetch_index)
    if index_complete "$index_file"; then
      die "Browser engine $version is already complete in $index_url; bump ENGINE_REVISION (or CEF in apps/browser-engine/Cargo.lock) to publish a new engine."
    fi
    echo "ok - $index_url does not yet have complete browser engine $version"
    ;;

  --assert-published)
    if [ -n "$source_rs" ]; then
      check_source_rs "$source_rs"
      echo "ok - release builds configure no browser engine source or trust rule; $index_url is not used"
      exit 0
    fi
    index_file=$(fetch_index)
    live_version=$(jq -r '.release.version' "$index_file")
    [ "$live_version" = "$version" ] ||
      die "Browser engine index $index_url serves '$live_version', expected '$version'."
    for target in "${ENGINE_TARGETS[@]}"; do
      target_valid "$index_file" "$target" ||
        die "Browser engine index $index_url lacks a valid '$target' target for $version."
      rel_url=$(jq -r --arg t "$target" '.release.targets[$t].url' "$index_file")
      expected_size=$(jq -r --arg t "$target" '.release.targets[$t].size' "$index_file")
      resolved=$(resolve_url "$index_url" "$rel_url")
      headers="$work/head-$target.txt"
      curl -fsSI --location --retry 3 --connect-timeout 15 --max-time 30 "$resolved" -o "$headers" ||
        die "Target '$target' archive is not reachable at $resolved."
      actual_size=$(tr -d '\r' < "$headers" | awk 'BEGIN{IGNORECASE=1} /^content-length:[[:space:]]*[0-9]+[[:space:]]*$/ {v=$2} END{print v}')
      [ -n "$actual_size" ] || die "Target '$target' at $resolved returned no Content-Length header."
      [ "$actual_size" = "$expected_size" ] ||
        die "Target '$target' at $resolved has Content-Length $actual_size, expected $expected_size."
    done
    live_linux_x64=$(jq -r '.release.targets["linux-x64"].sha256' "$index_file")
    [ "$live_linux_x64" = "$linux_x64_sha256" ] ||
      die "Published linux-x64 sha256 '$live_linux_x64' does not match Linux x64 app pin '$linux_x64_sha256'."
    live_linux_arm64=$(jq -r '.release.targets["linux-arm64"].sha256' "$index_file")
    [ "$live_linux_arm64" = "$linux_arm64_sha256" ] ||
      die "Published linux-arm64 sha256 '$live_linux_arm64' does not match Linux arm64 app pin '$linux_arm64_sha256'."
    echo "ok - $index_url serves $version (${#ENGINE_TARGETS[@]} targets verified, linux-x64 and linux-arm64 sha256 matched)"
    ;;
esac
