#!/bin/bash
# Lays out the pinned phone tools in tools/dist/<arch>/ (adb, scrcpy, scrcpy-server, licences) and
# tools/dist/kite-phone-companion.apk, checked by SHA-256. Downloads only what is missing.
# Usage: tools/fetch-tools.sh [arm64|x86_64|all]   (default: this Mac's architecture)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "$here/tools.conf"
dl="$here/dl"; dist="$here/dist"
mkdir -p "$dl" "$dist"

want="${1:-$(uname -m)}"
case "$want" in all) arches=(arm64 x86_64) ;; arm64|x86_64) arches=("$want") ;;
  *) echo "unknown architecture: $want" >&2; exit 2 ;; esac

fetch() { # url file sha256
  local url="$1" file="$2" sum="$3"
  if [[ -f "$file" ]] && [[ "$(shasum -a 256 "$file" | cut -d' ' -f1)" == "$sum" ]]; then return; fi
  echo "Downloading $(basename "$file")..."
  curl -fsSL --retry 3 -o "$file.part" "$url"
  local got; got="$(shasum -a 256 "$file.part" | cut -d' ' -f1)"
  if [[ "$got" != "$sum" ]]; then rm -f "$file.part"; echo "Checksum mismatch for $file: $got" >&2; exit 1; fi
  mv "$file.part" "$file"
}

for arch in "${arches[@]}"; do
  if [[ "$arch" == arm64 ]]; then asset="$SCRCPY_ASSET_ARM64"; sum="$SCRCPY_SHA256_ARM64"
  else asset="$SCRCPY_ASSET_X86_64"; sum="$SCRCPY_SHA256_X86_64"; fi
  fetch "https://github.com/Genymobile/scrcpy/releases/download/v$SCRCPY_VERSION/$asset" "$dl/$asset" "$sum"
  out="$dist/$arch"
  rm -rf "$out"; mkdir -p "$out"
  tar -xzf "$dl/$asset" -C "$out" --strip-components 1
  echo "$arch: $(ls "$out" | tr '\n' ' ')"
done

fetch "$COMPANION_URL" "$dl/kite-phone-companion.apk" "$COMPANION_SHA256"
for arch in "${arches[@]}"; do cp "$dl/kite-phone-companion.apk" "$dist/$arch/kite-phone-companion.apk"; done
