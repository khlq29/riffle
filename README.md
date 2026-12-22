<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="">
</p>

<h1 align="center">Riffle</h1>

<p align="center">A fast, full-screen photo viewer for the Mac.<br>Open one photo, then swipe through the whole folder.<br>Videos play when you reach them.</p>

<p align="center">
  <img src="docs/riffle-window.png" alt="Riffle showing a sunset over the sea, with round glass arrows at the sides and a glass strip of thumbnails along the bottom">
</p>

Double-click a photo and Riffle shows it full screen. To go through every other photo in the same folder, in name or date order, swipe with two fingers, roll the mouse wheel or press the arrow keys. Videos in the folder take their place among the photos and play when you reach them. A strip of thumbnails shows where you are. The strip and the arrows are made of Apple's Liquid Glass, and they fade away when you stop moving the mouse. Right-click a photo to copy it, share it or move it to the Trash.

<p align="center">
  <img src="docs/riffle-video.png" alt="Riffle playing a video of mountains by a lake, with a glass bar of video controls above the strip of thumbnails">
</p>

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

Riffle needs macOS 13 or later and runs natively on Apple silicon and Intel Macs. It has been tested on macOS 27, and every change is checked on Intel Macs with macOS 15 and 26: that Riffle opens a photo, full screen and in a window. macOS 13 and 14 should work too but haven't been tried.

## Make Riffle open your photos

1. In Finder, select a photo and press ⌘I.
2. Under **Open with**, choose Riffle, then click **Change All…**
3. Do the same for each kind of photo you have, such as JPEG, HEIC (iPhone photos) and PNG. Change All covers one kind at a time.

You can also drop photos, videos or a folder onto Riffle's icon, or choose File > Open.

### Letting Riffle see a folder

The first time you open a photo from Desktop, Documents, Downloads, another disk or a network drive, macOS asks whether Riffle may see the files in that folder. Click **Allow**, so Riffle can show you the other photos and videos there. After you update Riffle, macOS may ask again.

If you clicked Don't Allow, Riffle shows just the photo you opened, with a **Choose Folder…** button under it. Click it and choose the folder, or turn Riffle on in System Settings > Privacy & Security > Files & Folders.

## Using it

| To | Do this |
|---|---|
| Go to the next or previous photo | Swipe with two fingers, roll the mouse wheel, or press ← and →. Space and Shift-Space work too, except that on a video Space plays or pauses it. |
| Play or pause a video | Click it, or press Space |
| Move through a video, or turn its sound off | Use the bar under the video: drag its slider, or click the speaker. Riffle remembers whether you turned the sound off. |
| Jump to a photo | Click its thumbnail |
| Look along the thumbnails | Drag them, or scroll over them. They stay where you leave them until you go to another photo, change the order, or make the window wider or narrower; then they go back to the photo showing. |
| Go to the first or last photo | Home or End |
| Zoom | Double-click the photo, or the space beside it, to zoom in, and again to zoom out. Pinching, ⌘+ and ⌘− work too, and ⌘0 fits the photo again. Videos don't zoom. |
| Look around a zoomed photo | Drag it, or scroll |
| Copy, share or delete a photo | Right-click it, or its thumbnail: Open With, Copy, Share, Show in Finder, Set Desktop Picture (for photos) and Move to Trash |
| Copy the photo | ⌘C. Paste it into a message, a document or a Finder window. A video is copied as a file, for pasting into a Finder window or a message. |
| Move the photo to the Trash | ⌘⌫. ⌘Z puts it back. |
| Change the order | View > Sort By: Name, Date Added, Date Modified or Date Created. Dates put the newest first. |
| Hide or show the thumbnails | T |
| Enter or leave full screen | F or ⌃⌘F. Esc also leaves. |
| Move or resize the window | Drag the bar along the top, which darkens when the pointer is over it. Drag it to the left or right edge of the screen, or into a corner, to snap the window there (macOS 15 or later). Double-clicking the bar does what you chose in System Settings > Desktop & Dock. When Riffle is in front, a photo that isn't zoomed in, or a video, can be dragged too. Drag an edge or corner of the window to resize it. In full screen, press F or Esc first. |
| Show the photo in Finder | ⌘R |

To open photos in a window instead of full screen, turn off **View > Open Photos in Full Screen**.

<p align="center">
  <img src="docs/riffle-fullscreen.jpg" alt="Riffle in full screen, showing a moonlit mountain lake">
</p>

## What it opens

Riffle opens the photos macOS can read:
- JPEG, PNG, HEIC, AVIF and WebP
- GIF, and animated ones play
- TIFF
- RAW files from most cameras

and the videos macOS can play: MOV, MP4, M4V and 3GP. A video starts playing when you reach it, with its sound on unless you turned the sound off. The short video an iPhone keeps beside a Live Photo, under the same name, is left out, so you see that moment once, as a photo. Moving the photo to the Trash takes its video along, and ⌘Z brings both back. A file with sound but no picture plays its sound, and says so.

Photos are shown the right way up. Small ones are shown at their own size, not stretched to fill the screen, and when you zoom in you see every pixel.

So that a damaged or booby-trapped file can't use up your Mac's memory, very big files aren't opened: GIFs over 50 megapixels, and anything else over 300 megapixels. On a Mac with 16 GB of memory or less, files other than JPEG and HEIC have a lower limit: about 270 megapixels with 16 GB, and 130 with 8 GB. JPEG and HEIC files over that still open, but zooming in doesn't show every pixel. Photos with more than 8 bits a color, such as 10-bit HEIC and 16-bit PNG or TIFF, show every pixel only up to half as many: 150 megapixels, or about 134 with 16 GB and 67 with 8 GB. High dynamic range images, such as EXR and HDR files, take four times the memory, so their limit goes by the Mac's memory: about 34 megapixels with 8 GB, 67 with 16 GB, 100 with 24 GB and 134 with 32 GB, and 50 at most for HDR files. GIFs over 6 megapixels show without playing.

## Build it yourself

You need Apple's Command Line Tools, version 26 or newer. On macOS 26.2 or later, `xcode-select --install` gets them; for macOS 15, see [CONTRIBUTING.md](CONTRIBUTING.md#change-the-code). You don't need Xcode itself.

```sh
git clone https://github.com/khlq29/riffle.git
cd riffle
./build.sh install
```

`./build.sh` on its own builds `build/Riffle.app` without installing it. `./build.sh install` deletes that copy once Riffle is in Applications, so that Finder knows only one Riffle.

`./build.sh release` also makes the disk image and the zip for a release. To give the disk image its layout, install [dmgbuild](https://github.com/dmgbuild/dmgbuild) first.

## Uninstall

1. Quit Riffle and move it from Applications to the Trash.
2. To remove its settings too, run `defaults delete io.github.khlq29.riffle` in Terminal.

## License

[MIT](LICENSE)
