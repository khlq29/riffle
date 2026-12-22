# Contributing to Riffle

Bug reports, ideas and code are all welcome.

## Report a bug or suggest something

[Open an issue](https://github.com/khlq29/riffle/issues/new/choose). For a bug, the form asks for your Riffle and macOS versions, and how to make it happen again.

Issues are public, so don't attach a photo or screenshot you wouldn't want everyone to see. If a bug only happens with one file, say what made the file, such as an iPhone, a camera or an app, and how big it is.

Report security problems privately, as [SECURITY.md](SECURITY.md) explains.

## Change the code

You need Apple's Command Line Tools, version 26 or newer. You don't need Xcode. On macOS 26.2 or later, `xcode-select --install` gets them. On macOS 15 (15.6 or later) that command stops at version 16.4, so download version 26.3 from [Apple](https://developer.apple.com/download/all/?q=command%20line%20tools) instead.

1. Fork the repository, clone your fork and make a branch.
2. Make your change. The code is in `Sources`:

   | File | What it does |
   |---|---|
   | `main.swift`, `AppDelegate.swift` | Start Riffle and open the photos Finder hands it |
   | `ViewerWindowController.swift` | Runs the window: going from photo to photo, the keys and the menu commands |
   | `PhotoView.swift` | Shows a photo, and handles swiping, zooming and dragging |
   | `ThumbStrip.swift` | The strip of thumbnails |
   | `Video.swift` | Plays videos, with the bar of controls under them |
   | `PhotoList.swift` | Finds the photos and videos in a folder, sorts them and reads them |
   | `Controls.swift` | The title bar, and the arrows at the sides |
   | `MainMenu.swift` | The menu bar |
   | `Glass.swift` | The glass that the strip and the controls are made of |

3. Run `./build.sh` and try `build/Riffle.app`. Delete that copy when you're done, or Finder offers two Riffles under Open With.
4. Open a pull request that does one thing. Say how you checked it, and on which version of macOS.

GitHub then builds your change and checks that Riffle still shows a photo on macOS 15 and 26. Until a change of yours has been merged, each push waits for the maintainer to allow this.

To run a simpler version of the check yourself, use `tools/check-opens.sh build/Riffle.app` before you delete that copy. Riffle comes to the front while it runs, so leave the mouse and keyboard alone for half a minute.

Please keep these true:

- Riffle never goes online.
- It uses only what comes with macOS, with no other libraries.
- It runs on macOS 13 and later, so anything newer goes behind `if #available`.
