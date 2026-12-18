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
BUNDLE_ID=io.github.khlq29.riffle
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
work=""    # where the download goes
target=""  # where Riffle goes
staged=""  # the new copy, beside the old one until they swap
held=""    # the old copy, set aside until the new one is in place

say() { printf '%s\n' "$*"; }
die() { printf 'Riffle install: %s\n' "$*" >&2; exit 1; }

# However the install ends, even cut short: the old copy goes back if the new one isn't in its place,
# and what's left over is deleted, the old copy too once the new one is in.
finish() {
  if [ -n "$held" ] && [ -e "$held" ]; then
    if [ -e "$target" ]; then rm -rf "$held" 2>/dev/null || true; else mv "$held" "$target" 2>/dev/null || true; fi
  fi
  if [ -n "$staged" ]; then rm -rf "$staged" 2>/dev/null || true; fi
  if [ -n "$work" ]; then rm -rf "$work" 2>/dev/null || true; fi
}

main() {
  [ "$(uname -s)" = Darwin ] || die "Riffle is a Mac app, and this computer isn't a Mac."
  local version major
  version=$(sw_vers -productVersion)
  major=${version%%.*}
  [ "$major" -ge 13 ] || die "Riffle needs macOS 13 or later, and this Mac has macOS $version."

  local dir=${RIFFLE_DIR:-}
  if [ -n "$dir" ]; then
    # shellcheck disable=SC2088  # a ~ the shell left alone, as in RIFFLE_DIR="~/Apps"
    case "$dir" in
      "~") dir=$HOME ;;
      "~/"*) dir="$HOME/${dir#"~/"}" ;;
    esac
  else
    dir=/Applications
    if [ ! -w "$dir" ]; then
      dir="$HOME/Applications"
      if [ -e /Applications/Riffle.app ]; then
        say "You can't change apps in /Applications, so Riffle goes in $dir. The copy already in"
        say "/Applications stays as it is, and Finder may open that one: ask an administrator to delete it."
      fi
    fi
  fi
  mkdir -p "$dir" || die "couldn't make the folder $dir."
  dir=$(cd "$dir" && pwd -P) || die "couldn't open the folder $dir."  # a whole path, even if given from here

  target="$dir/Riffle.app"
  if [ -e "$target" ]; then
    local id
    id=$(defaults read "$target/Contents/Info" CFBundleIdentifier 2>/dev/null || true)
    [ "$id" = "$BUNDLE_ID" ] \
      || die "$target isn't Riffle, so it was left alone. Move it, or install somewhere else with RIFFLE_DIR."
    if [ "$(id -u)" -ne 0 ] && { [ ! -w "$dir" ] || [ -n "$(find "$target" ! -user "$(id -u)" -print -quit)" ]; }; then
      die "the copy of Riffle in $dir belongs to another account on this Mac. Update it from that account, or delete it and run this again."
    fi
  fi

  trap finish EXIT
  work=$(mktemp -d)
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

  # The new copy goes in beside the old one first, under a hidden name: copying it there, perhaps to
  # another disk, is what can fail, and the old copy hasn't been touched if it does. Then the two swap
  # names, and the old copy is deleted.
  staged="$dir/.Riffle.app.new-$$"
  mv "$app" "$staged" || die "couldn't copy Riffle into $dir."
  if [ -e "$target" ]; then
    held="$dir/.Riffle.app.old-$$"
    mv "$target" "$held" || die "couldn't replace the copy of Riffle that's already in $dir."
  fi
  if ! mv "$staged" "$target"; then
    if [ -n "$held" ] && ! mv "$held" "$target"; then
      local kept=$held
      held=""
      die "couldn't put Riffle in $dir, or put back the copy that was there: it's at $kept."
    fi
    held=""
    die "couldn't put Riffle in $dir."
  fi
  staged=""
  if [ -n "$held" ]; then
    rm -rf "$held" 2>/dev/null || say "The old copy of Riffle couldn't be deleted: it's at $held."
    held=""
  fi
  # copies left by an earlier install that was cut short, now that this one is in place
  local left
  for left in "$dir"/.Riffle.app.new-* "$dir"/.Riffle.app.old-*; do
    kill -0 "${left##*-}" 2>/dev/null && continue  # another install that's still going
    if [ -e "$left" ] && [ "$(defaults read "$left/Contents/Info" CFBundleIdentifier 2>/dev/null || true)" = "$BUNDLE_ID" ]; then
      rm -rf "$left" 2>/dev/null || true
    fi
  done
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
