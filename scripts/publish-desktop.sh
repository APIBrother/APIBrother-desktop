#!/usr/bin/env bash
# Publishes the desktop builds to the R2 bucket behind dl.apibrother.com, staged and verified like
# the CLI's release.yml: every file this build changes is uploaded to
# staging/desktop/<version>/<run>/ first, downloaded again from the public host and re-hashed, and
# only the re-hashed bytes are promoted to the bucket root. SHA256SUMS goes next and
# brocode-desktop-latest.json last, so a run that fails part-way leaves every customer download as
# it was.
#
# Usage: scripts/publish-desktop.sh [--version V] [--require PLATFORM[,PLATFORM]] <dir>
# <dir> holds whatever of brocode-desktop-win-x64.exe, brocode-desktop-linux-x64.tar.gz,
# brocode-desktop-darwin-arm64.zip, brocode-desktop-darwin-x64.zip was built.
# CLOUDFLARE_API_TOKEN (R2 object write) and CLOUDFLARE_ACCOUNT_ID must be in the environment, and
# R2_BUCKET names the bucket (default brocode). Uploads go through the pinned wrangler
# (WRANGLER_VERSION, default 4.172.1), so the tool that writes the manifest cannot change under a
# release.
#
# The manifest (brocode-desktop-latest.json) lists only what is here, and names each file the last
# manifest had but this build lacks in a warning: a missing macOS build (the CLI it bundles has no
# darwin binary yet) leaves the earlier one in the bucket and downloadable. A file whose bytes did
# not change is not re-uploaded. The version comes from --version, else the app's Info.plist inside
# the macOS arm64 zip, else the Windows app in brocode-desktop-windows-x64.zip. It is published here
# and in the manifest.
set -euo pipefail

DIR=""
VERSION=""
REQUIRE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION=${2:?--version needs a value}; shift 2 ;;
        --require) REQUIRE=${2:?--require needs a value}; shift 2 ;;
        -*) echo "publish-desktop: unknown option $1" >&2; exit 2 ;;
        *) DIR=$1; shift ;;
    esac
done
[[ -n $DIR && -d $DIR ]] || { echo "usage: publish-desktop.sh [--version V] [--require PLATFORM[,..]] DIR" >&2; exit 2; }
: "${CLOUDFLARE_API_TOKEN:?set CLOUDFLARE_API_TOKEN}"
: "${CLOUDFLARE_ACCOUNT_ID:?set CLOUDFLARE_ACCOUNT_ID}"
R2_BUCKET=${R2_BUCKET:-brocode}
PUBLIC=${PUBLIC_URL:-https://dl.apibrother.com}
WRANGLER_VERSION=${WRANGLER_VERSION:-4.172.1}
RUN=${GITHUB_RUN_ID:-$(date +%s)}

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

put() { # put <key> <file>
    npx --yes "wrangler@$WRANGLER_VERSION" r2 object put "$R2_BUCKET/$1" --file "$2" --remote
}

get() { # get <key> <file>
    curl -fsSL --retry 3 --retry-delay 2 "$PUBLIC/$1" -o "$2"
}

files=(
    "windows-x64|brocode-desktop-win-x64.exe"
    "linux-x64|brocode-desktop-linux-x64.tar.gz"
    "darwin-arm64|brocode-desktop-darwin-arm64.zip"
    "darwin-x64|brocode-desktop-darwin-x64.zip"
)
for platform in ${REQUIRE//,/ }; do
    found=false
    for entry in "${files[@]}"; do
        [ "${entry%%|*}" = "$platform" ] && found=true
    done
    [ "$found" = true ] || { echo "publish-desktop: unknown platform $platform" >&2; exit 2; }
    for entry in "${files[@]}"; do
        if [ "${entry%%|*}" = "$platform" ]; then
            file=${entry#*|}
            [[ -f $DIR/$file ]] || { echo "publish-desktop: $DIR has no $file, which $platform needs" >&2; exit 1; }
        fi
    done
done

if [ -z "$VERSION" ] && [ -f "$DIR/brocode-desktop-darwin-arm64.zip" ]; then
    VERSION=$(python3 - "$DIR/brocode-desktop-darwin-arm64.zip" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    print(plistlib.loads(z.read("Brocode.app/Contents/Info.plist"))["CFBundleShortVersionString"])
PY
)
fi
if [ -z "$VERSION" ] && [ -f "$DIR/brocode-desktop-windows-x64.zip" ]; then
    # `brocode-desktop --version` has no `--version-only` mode a Linux runner could run, so the
    # app's name and version are read from the exe's strings.
    VERSION=$(unzip -p "$DIR/brocode-desktop-windows-x64.zip" brocode-desktop.exe 2>/dev/null | strings | grep -oE 'brocode [0-9]+\.[0-9]+\.[0-9]+[^ ]* \([a-z]+\)' | head -1 | cut -d' ' -f2) || true
fi
if [ -z "$VERSION" ]; then
    echo "publish-desktop: no macOS zip to read the version from and no --version given" >&2
    exit 1
fi

STAGING="staging/desktop/$VERSION/$RUN"
old=$(curl -fsS --retry 3 "$PUBLIC/brocode-desktop-latest.json" 2>/dev/null) || true
[[ -n $old ]] || old='{}'
case $old in \{*) ;; *) old='{}' ;; esac

for entry in "${files[@]}"; do
    platform=${entry%%|*}
    file=${entry#*|}
    [ -f "$DIR/$file" ] && continue
    note=$(jq -r --arg p "$platform" '.files[]? | select(.platform == $p) | "manifest: no '"$file"' in this build; dl.apibrother.com keeps publishing the last one (\(.sha256[0:12]))"' <<<"$old" 2>/dev/null || true)
    [ -z "$note" ] && note="manifest: no $file in this build, and none published before (dl.apibrother.com has no $platform download)"
    echo "warning: $note" >&2
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "- warning: $note" >> "$GITHUB_STEP_SUMMARY"; fi
done

# The manifest, SHA256SUMS and the list of files whose bytes changed. Hashes are computed here and
# checked again after the staged round-trip; nothing downstream is trusted.
python3 - "$DIR" "$VERSION" "$old" "${files[@]}" <<'PY'
import datetime, hashlib, json, os, sys
directory, version, old = sys.argv[1], sys.argv[2], json.loads(sys.argv[3] or "{}")
entries, sums, changed = [], [], []
for spec in sys.argv[4:]:
    platform, name = spec.split("|")
    path = os.path.join(directory, name)
    if not os.path.exists(path):
        continue
    digest, size = hashlib.sha256(), 0
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
            size += len(chunk)
    sha = digest.hexdigest()
    prior = next((e for e in old.get("files", []) if e.get("name") == name), None)
    if not prior or prior.get("sha256") != sha:
        changed.append(name)
        print("upload", name, f"{size:,} bytes", sha[:12])
    else:
        print("keep", name)
    entries.append({"platform": platform, "name": name, "bytes": size, "sha256": sha})
    sums.append(f"{sha} *{name}")
built = datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")
with open(os.path.join(directory, "brocode-desktop-latest.json"), "w") as f:
    json.dump({"version": version, "builtAt": built, "files": entries}, f, indent=2)
with open(os.path.join(directory, "SHA256SUMS"), "w") as f:
    f.write("\n".join(sums) + ("\n" if sums else ""))
with open(os.path.join(directory, "upload.txt"), "w") as f:
    f.write("\n".join(changed) + ("\n" if changed else ""))
print("version", version, "built", built, "platforms", ", ".join(e["platform"] for e in entries))
PY

verified="$DIR/.verified"
rm -rf "$verified"
mkdir -p "$verified"

# Stage every changed file, then read it back from the public host and hash what arrived. Only
# those bytes are promoted, so a partial or corrupted upload never reaches the root.
while IFS= read -r file; do
    [ -n "$file" ] || continue
    put "$STAGING/$file" "$DIR/$file"
    get "$STAGING/$file" "$verified/$file"
    got=$(sha256 "$verified/$file")
    want=$(sha256 "$DIR/$file")
    [ "$got" = "$want" ] || {
        echo "::error::$STAGING/$file read back as $got, not the $want this build hashed; nothing was published" >&2
        exit 1
    }
    echo "verified $file $got"
done < "$DIR/upload.txt"

# SHA256SUMS and the manifest go through the same round-trip: they are the files readers depend on.
for file in SHA256SUMS brocode-desktop-latest.json; do
    put "$STAGING/$file" "$DIR/$file"
    get "$STAGING/$file" "$verified/$file"
    cmp -s "$DIR/$file" "$verified/$file" || {
        echo "::error::$STAGING/$file read back changed; nothing was published" >&2
        exit 1
    }
done

# Promote the verified bytes. Binaries first, then SHA256SUMS, then the manifest last.
while IFS= read -r file; do
    [ -n "$file" ] || continue
    put "$file" "$verified/$file"
    printf '%s -> %s\n' "$file" "$PUBLIC/$file"
done < "$DIR/upload.txt"
put SHA256SUMS "$verified/SHA256SUMS"
put brocode-desktop-latest.json "$verified/brocode-desktop-latest.json"

# The manifest is the last thing a reader sees; prove it is live and that every file it names
# answers before this run reports success.
get brocode-desktop-latest.json "$verified/live-manifest.json"
cmp -s "$DIR/brocode-desktop-latest.json" "$verified/live-manifest.json" || {
    echo "::error::the published manifest does not match what this run staged" >&2
    exit 1
}
while IFS= read -r name; do
    [ -n "$name" ] || continue
    code=$(curl -s -o /dev/null -w '%{http_code}' -I --retry 3 "$PUBLIC/$name")
    [ "$code" = 200 ] || {
        echo "::error::$PUBLIC/$name answers $code after the manifest was published" >&2
        exit 1
    }
done < <(jq -r '.files[].name' "$verified/live-manifest.json")

rm -f "$DIR/upload.txt"
rm -rf "$verified"
echo "published version $VERSION to $PUBLIC (staged at $STAGING)"
