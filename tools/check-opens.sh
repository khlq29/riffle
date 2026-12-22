#!/bin/bash
# Opens a photo with Riffle, in full screen and then in a window, and checks each time that Riffle shows
# the right kind of window and stays open. GitHub runs this on older versions of macOS (see
# .github/workflows/build.yml). Riffle comes to the front while it runs, so on your own Mac leave the
# mouse and keyboard alone for half a minute.
#
#   tools/check-opens.sh path/to/Riffle.app [folder]
#
# With a folder, it also saves a picture of the screen there each time, and checks that the photo is in
# the middle of it. macOS allows that only if your terminal may record the screen. If Riffle shows the
# wrong window or none, a report of what it was doing goes there too.
set -euo pipefail

app=$(cd "${1:?which Riffle.app?}" && pwd -P)
screens=${2:-}
work=$(mktemp -d)
pid=""

finish() {
  if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; fi
  rm -rf "$work"
}
trap finish EXIT

die() { echo "check-opens: $*" >&2; exit 1; }

# A plain green photo, made from a picture of one green dot, among the pictures in docs/
make_photos() {
  mkdir "$work/photos"
  cp "$(dirname "$0")/../docs/"*.jpg "$(dirname "$0")/../docs/"*.png "$work/photos"
  printf 'BM\x3a\0\0\0\0\0\0\0\x36\0\0\0\x28\0\0\0\x01\0\0\0\x01\0\0\0\x01\0\x18\0\0\0\0\0\x04\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\xc8\0\0' > "$work/dot.bmp"
  sips -z 1200 1600 -s format jpeg "$work/dot.bmp" --out "$work/photos/green.jpg" >/dev/null
}

# The process that runs this copy of Riffle
riffle() {
  local id path
  ps -axo pid=,comm= | while read -r id path; do
    if [ "$path" = "$app/Contents/MacOS/Riffle" ]; then echo "$id"; fi
  done
}

# "full screen" if process $1 has a window as wide as the screen it's on, "window" if it has a smaller
# one that's still big enough for a photo, and nothing if it has neither.
showing() {
  osascript -l JavaScript - "$1" <<'JS'
ObjC.import('AppKit');
function run(argv) {
  const screens = $.NSScreen.screens.js.map(s => s.frame);
  const all = $.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly, $.kCGNullWindowID);
  const windows = (ObjC.deepUnwrap(ObjC.castRefToObject(all)) || [])
    .filter(w => String(w.kCGWindowOwnerPID) === argv[0] && w.kCGWindowLayer === 0)
    .map(w => w.kCGWindowBounds);
  if (windows.some(w => screens.some(s => w.X === s.origin.x && w.Width === s.size.width))) return 'full screen';
  return windows.some(w => w.Width >= 480 && w.Height >= 300) ? 'window' : '';
}
JS
}

# Whether the dot in the middle of picture $1 is green
green() {
  [ "$(osascript -l JavaScript - "$1" <<'JS'
ObjC.import('AppKit');
function run(argv) {
  const picture = $.NSBitmapImageRep.imageRepWithData($.NSData.dataWithContentsOfFile(argv[0]));
  const dot = picture.colorAtXY(Math.floor(picture.pixelsWide / 2), Math.floor(picture.pixelsHigh / 2))
    .colorUsingColorSpace($.NSColorSpace.sRGBColorSpace);
  return dot.greenComponent > 0.6 && dot.redComponent < 0.4 && dot.blueComponent < 0.4;
}
JS
)" = true ]
}

# Opens the photo as Finder does, with the settings after the first word, and waits for "full screen" or
# "window".
check() {
  local want=$1 seen="" picture=""
  shift
  open -n -a "$app" "$work/photos/green.jpg" --args "$@"
  for _ in $(seq 60); do
    pid=$(riffle)
    if [ -n "$pid" ]; then seen=$(showing "$pid" || true); fi
    if [ "$seen" = "$want" ]; then break; fi
    sleep 0.5
  done
  sleep 3  # long enough for the photo and the thumbnails to load, or for a crash
  if [ -n "$pid" ]; then seen=$(showing "$pid" || true); fi  # it may have changed since
  if [ -n "$screens" ]; then
    picture="$screens/$want.png"
    screencapture -x "$picture" || die "couldn't take a picture of the screen"
  fi
  [ -n "$pid" ] || die "Riffle didn't start"
  kill -0 "$pid" 2>/dev/null || die "Riffle quit by itself"
  if [ "$seen" != "$want" ]; then
    # it tells a fault in Riffle from one in the Mac, such as a part of macOS that doesn't answer
    if [ -n "$screens" ]; then sample "$pid" 1 -file "$screens/what Riffle was doing.txt" >/dev/null 2>&1 || true; fi
    die "expected Riffle to show \"$want\", but got \"${seen:-no window}\""
  fi
  if [ -z "$picture" ]; then
    echo "$want: Riffle showed it and stayed open"
  else
    green "$picture" || die "the photo isn't in the middle of the screen: see $picture"
    echo "$want: Riffle showed it with the photo in the middle, and stayed open"
  fi
  kill "$pid"
  for _ in $(seq 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  pid=""
}

[ -z "$(riffle)" ] || die "this copy of Riffle is open already: quit it first"
if [ -n "$screens" ]; then
  mkdir -p "$screens"
  rm -f "$screens/what Riffle was doing.txt"  # from an earlier check
fi
echo "macOS $(sw_vers -productVersion), $(uname -m)"
make_photos
check "full screen" -openFullScreen YES
check "window" -openFullScreen NO
