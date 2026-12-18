<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="">
</p>

<h1 align="center">Riffle</h1>

<p align="center">A fast, full-screen photo viewer for the Mac.<br>Open one photo, then swipe through the whole folder.</p>

<p align="center">
  <img src="docs/riffle-window.png" alt="Riffle showing a sunset over the sea, with round glass arrows at the sides and a glass strip of thumbnails along the bottom">
</p>

Double-click a photo and Riffle shows it full screen. To go through every other photo in the same folder, in name order, swipe with two fingers, roll the mouse wheel or press the arrow keys. A strip of thumbnails shows where you are. The strip and the arrows are made of Apple's Liquid Glass, and they fade away when you stop moving the mouse.

Riffle never goes online and collects nothing.

## Install

Paste this into Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/khlq29/riffle/main/install.sh | bash
```

That puts Riffle in your Applications folder. Run the same command again whenever you want the latest version.

**Or download it.** Get `Riffle.dmg` from the [latest release](https://github.com/khlq29/riffle/releases/latest), open it and drag Riffle into Applications.

The first time you open a downloaded copy, macOS says it can't verify Riffle, because Riffle isn't notarized by Apple (notarizing needs a paid developer account). To open it anyway, you only do this once:

1. Close that message.
2. Open System Settings > Privacy & Security.
3. Scroll down to the line about Riffle and click Open Anyway.

The Terminal command above avoids this step.

Riffle needs macOS 13 or later and runs natively on Apple silicon and Intel Macs. It has been tested on macOS 27. Earlier versions back to macOS 13 should work but haven't been tried yet.

## Make Riffle open your photos

1. In Finder, select a photo and press ⌘I.
2. Under **Open with**, choose Riffle, then click **Change All…**
3. Do the same for each kind of photo you have, such as JPEG, HEIC (iPhone photos) and PNG. Change All covers one kind at a time.

You can also drop photos or a folder onto Riffle's icon, or choose File > Open.

## Using it

| To | Do this |
|---|---|
| Go to the next or previous photo | Swipe with two fingers, roll the mouse wheel, or press ← and →. Space and Shift-Space work too. |
| Jump to a photo | Click its thumbnail |
| Go to the first or last photo | Home or End |
| Zoom | Pinch, press ⌘+ and ⌘−, or double-click. ⌘0 fits the photo again. Drag to look around. |
| Hide or show the thumbnails | T |
| Enter or leave full screen | F or ⌃⌘F. Esc also leaves. |
| Show the photo in Finder | ⌘R |

To open photos in a window instead of full screen, turn off **View > Open Photos in Full Screen**.

<p align="center">
  <img src="docs/riffle-fullscreen.jpg" alt="Riffle in full screen, showing a moonlit mountain lake">
</p>

## What it opens

Riffle opens anything macOS can read:
- JPEG, PNG, HEIC and WebP
- GIF, and animated ones play
- TIFF
- RAW files from most cameras

Photos are shown the right way up and at full resolution, and small ones are never stretched past their real size.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`). You don't need Xcode itself.

```sh
git clone https://github.com/khlq29/riffle.git
cd riffle
./build.sh install
```

`./build.sh` on its own builds `build/Riffle.app` without installing it.

`./build.sh release` also makes the disk image and the zip for a release. To give the disk image its layout, install [dmgbuild](https://github.com/dmgbuild/dmgbuild) first.

## Uninstall

1. Quit Riffle and move it from Applications to the Trash.
2. To remove its settings too, run `defaults delete io.github.khlq29.riffle` in Terminal.

## License

[MIT](LICENSE)
