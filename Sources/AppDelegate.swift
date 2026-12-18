import AppKit
import UniformTypeIdentifiers

/// The app's name as its Info.plist gives it, for menus and messages.
let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Riffle"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewer: ViewerWindowController?
    private var gotPhotos = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["openFullScreen": true, "showThumbnails": true])
        NSApp.mainMenu = MainMenu.make()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from Terminal with photos: Riffle photo.jpg. A word starting with - is a setting and
        // the word after it its value, such as -openFullScreen NO.
        var paths: [String] = []
        var words = CommandLine.arguments.dropFirst().makeIterator()
        while let word = words.next() {
            if word.hasPrefix("-") { _ = words.next() } else { paths.append(word) }
        }
        if !paths.isEmpty { open(paths.map { URL(fileURLWithPath: $0) }) }
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        // Started on its own, not by opening a photo: ask which photos to show.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if !self.gotPhotos { self.openDocument(nil) }
        }
    }

    /// Double-clicked photos, photos dropped on the Dock icon, and "Open With".
    func application(_ sender: NSApplication, open urls: [URL]) { open(urls) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        // what Riffle can show, as in Info.plist: not every image, as SVG and Illustrator files are images too
        panel.allowedContentTypes = PhotoList.readable.compactMap { UTType($0) } + [.rawImage, .folder]
            + PhotoList.videoKinds
        panel.message = "Choose photos and videos, or a folder of them"
        if panel.runModal() == .OK {
            open(panel.urls)
        } else if viewer == nil {
            NSApp.terminate(nil)
        }
    }

    private func open(_ urls: [URL]) {
        gotPhotos = true
        let controller = viewer ?? ViewerWindowController()
        viewer = controller
        controller.open(urls)
    }
}
