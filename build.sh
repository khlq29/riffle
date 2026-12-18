#!/bin/bash
# Builds Riffle with the Swift compiler in Apple's Command Line Tools; Xcode isn't needed.
#
#   ./build.sh           build build/Riffle.app, for Apple silicon and Intel Macs
#   ./build.sh install   build it, then put it in /Applications (~/Applications if that isn't writable)
#   ./build.sh release   build it, then make dist/Riffle.dmg and dist/Riffle.zip, each with a .sha256
#                        file; the disk image is laid out by dmgbuild if it's installed (pip install dmgbuild)
#   ./build.sh icon      redraw Resources/Riffle.icns from tools/make-icon.swift
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Riffle.app
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

build() {
  rm -rf "$APP" build/bin
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/bin
  for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -o "build/bin/Riffle-$arch" Sources/*.swift
  done
  lipo -create -output "$APP/Contents/MacOS/Riffle" build/bin/Riffle-arm64 build/bin/Riffle-x86_64
  cp Info.plist "$APP/Contents/Info.plist"
  cp Resources/Riffle.icns "$APP/Contents/Resources/"
  codesign --force --sign - "$APP"  # an ad hoc signature: Apple silicon won't run an app without one
  echo "Built $APP $(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)"
}

install_app() {
  local dir=/Applications
  if [ ! -w "$dir" ]; then dir="$HOME/Applications"; mkdir -p "$dir"; fi
  rm -rf "$dir/Riffle.app"
  ditto "$APP" "$dir/Riffle.app"
  "$LSREGISTER" -f "$dir/Riffle.app"  # so Open With offers Riffle for photos straight away
  echo "Installed $dir/Riffle.app"
}

disk_image() {
  swift tools/make-dmg-background.swift build/dmg-background.png 1
  swift tools/make-dmg-background.swift build/dmg-background@2x.png 2
  tiffutil -cathidpicheck build/dmg-background.png build/dmg-background@2x.png -out build/dmg-background.tiff
  if command -v dmgbuild >/dev/null; then
    dmgbuild -s tools/dmg-settings.py -D app="$APP" -D background=build/dmg-background.tiff Riffle dist/Riffle.dmg
  else
    echo "dmgbuild isn't installed (pip install dmgbuild), so the disk image has no background or layout" >&2
    local stage=build/dmg
    rm -rf "$stage"
    mkdir -p "$stage"
    ditto "$APP" "$stage/Riffle.app"
    ln -s /Applications "$stage/Applications"
    hdiutil create -volname Riffle -srcfolder "$stage" -fs HFS+ -format UDZO -ov dist/Riffle.dmg
  fi
}

release() {
  rm -rf dist
  mkdir -p dist
  ditto -c -k --keepParent "$APP" dist/Riffle.zip
  disk_image
  (cd dist && for file in Riffle.dmg Riffle.zip; do shasum -a 256 "$file" > "$file.sha256"; done)
  ls -l dist
}

icon() {
  local work=build/icon
  rm -rf "$work"
  mkdir -p "$work/Riffle.iconset" Resources
  swift tools/make-icon.swift "$work/icon.png" --tile
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$work/icon.png" --out "$work/Riffle.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$work/icon.png" --out "$work/Riffle.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$work/Riffle.iconset" -o Resources/Riffle.icns
  echo "Drew Resources/Riffle.icns"
}

case "${1:-}" in
  "") build ;;
  install) build; install_app ;;
  release) build; release ;;
  icon) icon ;;
  *) echo "usage: ./build.sh [install | release | icon]" >&2; exit 1 ;;
esac
