#!/bin/bash
# Builds KiteOS Phone for macOS: tests, the pinned tools (checked by SHA-256), a universal release build,
# the app bundle out/KitePhone.app (ad-hoc signed) and out/KitePhone-<version>-macos.zip.
# The bundle carries the window apps' program at Contents/Helpers/KitePhoneWindow (Launchers hard-links it into
# ~/Applications/Apps on <phone>/<App>.app, one per phone app).
# Usage: ./build.sh [--no-tests] [--arm64-only]      OUT=<folder> ./build.sh   builds into <folder> instead of out/
set -euo pipefail
cd "$(dirname "$0")"
tests=1; arches=(arm64 x86_64)
for a in "$@"; do
  case "$a" in --no-tests) tests=0 ;; --arm64-only) arches=(arm64) ;; *) echo "unknown option $a" >&2; exit 2 ;; esac
done

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
echo "KiteOS Phone $version"

if (( ${#arches[@]} == 2 )); then tools/fetch-tools.sh all; else tools/fetch-tools.sh arm64; fi

if (( tests )); then
  echo "Testing..."
  # swift-testing's macro plugin is now and then left off a compile command when test targets build in parallel
  # ("plugin for module 'TestingMacros' not found"); build serially and try again when that is the only error.
  # Each try gets further (finished modules are kept), so build the tests first, then run them.
  log="$(mktemp)"; built=0
  for try in 1 2 3 4 5 6 7 8; do
    if swift build --build-tests -j 1 >"$log" 2>&1; then built=1; break; fi
    grep -q "plugin for module 'TestingMacros' not found" "$log" || break
    echo "  (test build hit the TestingMacros plugin flake, try $try)"
  done
  if (( ! built )); then grep -E 'error:' "$log" | head -n 20; rm -f "$log"; exit 1; fi
  # one test at a time: several tests use real processes, sockets and the main thread, and on a small machine
  # (GitHub's runner) running them all at once starved them into timeouts
  if ! swift test --skip-build --no-parallel >"$log" 2>&1; then grep -E 'Test run with|✘' "$log"; tail -n 40 "$log"; rm -f "$log"; exit 1; fi
  grep -E 'Test run with' "$log"
  rm -f "$log"
fi

out="${OUT:-out}"
bins=(); helpers=()
for arch in "${arches[@]}"; do
  echo "Building $arch..."
  for product in KitePhone KitePhoneWindow; do
    swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path ".build-release-$arch" --product "$product" \
      2>&1 | grep -vE 'ld: warning: search path' | tail -n 2
  done
  binpath="$(swift build -c release --triple "$arch-apple-macosx14.0" --scratch-path ".build-release-$arch" --show-bin-path)"
  bins+=("$binpath/KitePhone"); helpers+=("$binpath/KitePhoneWindow")
done

app="$out/KitePhone.app"
# (a new file, never one written over: window apps hard-linked to the old helper keep running from it)
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/tools"
lipo -create "${bins[@]}" -output "$app/Contents/MacOS/KitePhone"
lipo -create "${helpers[@]}" -output "$app/Contents/Helpers/KitePhoneWindow"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"

t="$app/Contents/Resources/tools"
cp tools/dist/arm64/adb tools/dist/arm64/scrcpy-server tools/dist/arm64/kite-phone-companion.apk "$t/"
cp tools/dist/arm64/LICENSE "$t/LICENSE-scrcpy"
scrcpys=(); for arch in "${arches[@]}"; do scrcpys+=("tools/dist/$arch/scrcpy"); done
lipo -create "${scrcpys[@]}" -output "$t/scrcpy"
chmod +x "$t/adb" "$t/scrcpy"

codesign --force --sign - "$t/adb" "$t/scrcpy"
# nested code first (Contents/Helpers), then the bundle; the window apps are never signed themselves (that would
# rewrite the shared file): they run this signed program
codesign --force --sign - --identifier org.kiteos.Phone.window "$app/Contents/Helpers/KitePhoneWindow"
codesign --force --sign - --identifier org.kiteos.Phone "$app"
codesign --verify --strict "$app"

# The launch splash drawn off screen (no window), light and dark, for a look without a Mac at hand:
# out/splash-preview-light.png and -dark.png. A failure only warns.
rm -f "$out"/splash-preview-*.png
if "$app/Contents/Helpers/KitePhoneWindow" --splash-preview "$out" Resources/AppIcon.icns >"$out/splash.log" 2>&1; then
  echo "Splash preview: $out/splash-preview-light.png, $out/splash-preview-dark.png"
else
  echo "warning: splash preview failed: $(tr '\n' ' ' <"$out/splash.log")"
fi
rm -f "$out/splash.log"

zip="$out/KitePhone-$version-macos.zip"
rm -f "$zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
echo "Made $app and $zip ($(du -h "$zip" | cut -f1))"
