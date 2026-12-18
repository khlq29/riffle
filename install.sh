#!/bin/bash
# Installs Riffle, a photo viewer for macOS, from its latest release on GitHub:
#
#   curl -fsSL https://raw.githubusercontent.com/khlq29/riffle/main/install.sh | bash
#
# Riffle goes in /Applications, or in ~/Applications if you can't write to /Applications. Run the same
# command again to update. To put it somewhere else: ... | RIFFLE_DIR=~/Apps bash
#
# Installed this way, Riffle opens without the "Apple could not verify" warning that a copy downloaded in
# a browser gets, because curl doesn't mark what it downloads as coming from the internet.
set -euo pipefail

REPO=khlq29/riffle
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
work=""

say() { printf '%s\n' "$*"; }
die() { printf 'Riffle install: %s\n' "$*" >&2; exit 1; }

main() {
  [ "$(uname -s)" = Darwin ] || die "Riffle is a Mac app, and this computer isn't a Mac."
  local version major
  version=$(sw_vers -productVersion)
  major=${version%%.*}
  [ "$major" -ge 13 ] || die "Riffle needs macOS 13 or later, and this Mac has macOS $version."

  local dir=${RIFFLE_DIR:-}
  if [ -z "$dir" ]; then
    dir=/Applications
    [ -w "$dir" ] || dir="$HOME/Applications"
  fi
  mkdir -p "$dir" || die "couldn't make the folder $dir."

  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  local url="https://github.com/$REPO/releases/latest/download"
  say "Downloading Riffle..."
  curl -fsSL --retry 2 -o "$work/Riffle.zip" "$url/Riffle.zip" \
    || die "the download failed. Check your internet connection and try again."
  curl -fsSL --retry 2 -o "$work/Riffle.zip.sha256" "$url/Riffle.zip.sha256" \
    || die "the checksum didn't download. Try again."
  (cd "$work" && shasum -a 256 --check --status Riffle.zip.sha256) \
    || die "the download is damaged: its checksum doesn't match. Try again."
  ditto -x -k "$work/Riffle.zip" "$work/unpacked" || die "couldn't unpack the download."
  local app="$work/unpacked/Riffle.app"
  [ -d "$app" ] || die "the download doesn't contain Riffle.app."
  codesign --verify --strict "$app" 2>/dev/null || die "Riffle's signature doesn't check out, so it wasn't installed."

  local target="$dir/Riffle.app"
  if [ -e "$target" ]; then
    rm -rf "$target" || die "couldn't replace the copy of Riffle that's already in $dir."
  fi
  ditto "$app" "$target" || die "couldn't copy Riffle into $dir."
  "$LSREGISTER" -f "$target" >/dev/null 2>&1 || true  # so Open With offers Riffle for photos straight away

  say "Riffle $(defaults read "$target/Contents/Info" CFBundleShortVersionString 2>/dev/null) is installed in $dir."
  if pgrep -x Riffle >/dev/null 2>&1; then
    say "Riffle is open: quit it and open it again to use this version."
  fi
  say ""
  say "To open your photos with Riffle: in Finder, select a photo, press Command-I, choose Riffle under"
  say "\"Open with\" and click \"Change All\". Do the same for each kind of photo you have, such as HEIC and PNG."
}

main "$@"
