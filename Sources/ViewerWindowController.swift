import AppKit

/// The viewer: one window with the photo filling it, the thumbnail strip floating over its bottom and
/// arrows at its sides. The controls fade away while you look, and come back when the mouse moves.
final class ViewerWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let photoView = PhotoView()
    private let strip = ThumbStrip()
    private let back = ArrowButton(next: false)
    private let forward = ArrowButton(next: true)
    private let loader = ImageLoader()
    private var photos: [URL] = []
    private var index = 0
    private var controlsShown = true
    private var idleTimer: Timer?
    private var stripWidth: NSLayoutConstraint?
    private let defaults = UserDefaults.standard
    private var showStrip: Bool { defaults.bool(forKey: "showThumbnails") }

    init() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let window = ViewerWindow(
            contentRect: screen.insetBy(dx: screen.width * 0.12, dy: screen.height * 0.1),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 520, height: 380)
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        window.delegate = self
        window.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        window.onMouseMoved = { [weak self] in self?.wake() }
        layOut(in: window)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func layOut(in window: NSWindow) {
        let root = NSView()
        window.contentView = root
        for view in [photoView, strip, back, forward] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        // The strip asks for room for every thumbnail, but below .windowSizeStayPut (500), so it never
        // makes the window bigger to get it: at .defaultHigh, 60 photos made the window 5,110 points wide.
        let width = strip.widthAnchor.constraint(equalToConstant: 400)
        width.priority = NSLayoutConstraint.Priority(490)
        stripWidth = width
        NSLayoutConstraint.activate([
            photoView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            photoView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            photoView.topAnchor.constraint(equalTo: root.topAnchor),
            photoView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            strip.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            strip.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            strip.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -48),
            width,
            back.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            back.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            forward.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            forward.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])
        photoView.onPage = { [weak self] step in self?.go(by: step) }
        back.onClick = { [weak self] in self?.go(by: -1) }
        forward.onClick = { [weak self] in self?.go(by: 1) }
        strip.onPick = { [weak self] index in
            guard let self else { return }
            self.show(at: index)
            self.window?.makeFirstResponder(self.photoView)
        }
    }

    // MARK: Opening

    /// One photo: show it, and every other photo in its folder. Several photos: just those. A folder:
    /// every photo in it.
    func open(_ urls: [URL]) {
        var list: [URL]
        var start: URL?
        if urls.count == 1, let url = urls.first {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                list = PhotoList.photos(in: url)
            } else {
                list = PhotoList.photos(in: url.deletingLastPathComponent())
                if !list.contains(where: { $0.lastPathComponent == url.lastPathComponent }) {
                    list = PhotoList.sorted(list + [url])
                }
                start = url
            }
        } else {
            list = PhotoList.sorted(urls.filter(PhotoList.isPhoto))
        }
        photos = list
        strip.photos = list
        stripWidth?.constant = strip.preferredWidth

        if let window, !window.isVisible {
            showWindow(nil)
            window.makeFirstResponder(photoView)
            if defaults.bool(forKey: "openFullScreen"), !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
        }
        guard !list.isEmpty else {
            let name = urls.first?.lastPathComponent ?? "this folder"
            window?.title = name
            photoView.show(message: "There are no photos in “\(name)”.")
            updateControls()
            return
        }
        let first = start.flatMap { url in list.firstIndex { $0.lastPathComponent == url.lastPathComponent } } ?? 0
        show(at: first)
        wake()
    }

    // MARK: Moving between photos

    func show(at newIndex: Int) {
        guard photos.indices.contains(newIndex) else { return }
        index = newIndex
        let url = photos[newIndex]
        let position = "\(newIndex + 1) of \(photos.count)"
        window?.title = url.lastPathComponent
        window?.subtitle = position
        window?.representedURL = url
        strip.show(newIndex, caption: "\(url.lastPathComponent)   ·   \(position)")
        updateControls()
        loader.load(url) { [weak self] photo in
            guard let self, self.photos.indices.contains(self.index), self.photos[self.index] == url else { return }
            guard let photo else { return self.photoView.show(message: "This photo can't be opened.") }
            self.photoView.show(photo)
            let size = "\(Int(photo.pixels.width)) × \(Int(photo.pixels.height))"
            self.strip.setCaption("\(url.lastPathComponent)   ·   \(position)   ·   \(size)")
        }
        // Read the photos either side now, so the next one shows at once.
        loader.preload([newIndex + 1, newIndex - 1, newIndex + 2].filter(photos.indices.contains).map { photos[$0] })
    }

    func go(by step: Int) {
        let target = max(0, min(photos.count - 1, index + step))
        if target != index { show(at: target) }
    }

    // MARK: Controls that fade

    private func updateControls() {
        strip.isHidden = !(controlsShown && showStrip && !photos.isEmpty)
        back.isHidden = !(controlsShown && index > 0)
        forward.isHidden = !(controlsShown && index < photos.count - 1)
    }

    /// The mouse moved: show the controls, and hide them again after a few still seconds.
    private func wake() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in self?.idle() }
        guard !controlsShown else { return }
        controlsShown = true
        updateControls()
        fade(to: 1)
    }

    private func idle() {
        guard let window, let root = window.contentView else { return }
        let mouse = root.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if [strip, back, forward].contains(where: { !$0.isHidden && $0.frame.contains(mouse) }) {
            return wake()  // not while the mouse is on them
        }
        controlsShown = false
        fade(to: 0) { [weak self] in
            if self?.controlsShown == false { self?.updateControls() }
        }
        if window.styleMask.contains(.fullScreen) { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func fade(to alpha: CGFloat, then done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = alpha > 0 ? 0.15 : 0.45
            for view in [strip, back, forward] as [NSView] { view.animator().alphaValue = alpha }
        }, completionHandler: done)
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let key = event.charactersIgnoringModifiers?.unicodeScalars.first.map({ Int($0.value) }) else { return false }
        switch key {
        case NSRightArrowFunctionKey, NSDownArrowFunctionKey, NSPageDownFunctionKey: go(by: 1)
        case NSLeftArrowFunctionKey, NSUpArrowFunctionKey, NSPageUpFunctionKey: go(by: -1)
        case NSHomeFunctionKey: show(at: 0)
        case NSEndFunctionKey: show(at: photos.count - 1)
        case 0x20: go(by: event.modifierFlags.contains(.shift) ? -1 : 1)  // space
        case 0x1B:  // Esc
            guard let window, window.styleMask.contains(.fullScreen) else { return false }
            window.toggleFullScreen(nil)
        case 0x66: window?.toggleFullScreen(nil)  // f
        case 0x74: toggleThumbnails(nil)          // t
        default: return false
        }
        return true
    }

    // MARK: Menu commands

    @objc func nextPhoto(_ sender: Any?) { go(by: 1) }
    @objc func previousPhoto(_ sender: Any?) { go(by: -1) }
    @objc func firstPhoto(_ sender: Any?) { show(at: 0) }
    @objc func lastPhoto(_ sender: Any?) { show(at: photos.count - 1) }
    @objc func zoomIn(_ sender: Any?) { photoView.zoom(by: 1.5) }
    @objc func zoomOut(_ sender: Any?) { photoView.zoom(by: 1 / 1.5) }
    @objc func zoomToFit(_ sender: Any?) { photoView.fit() }

    @objc func toggleThumbnails(_ sender: Any?) {
        defaults.set(!showStrip, forKey: "showThumbnails")
        if showStrip { strip.alphaValue = controlsShown ? 1 : 0 }
        updateControls()
        wake()
    }

    @objc func toggleOpenFullScreen(_ sender: Any?) {
        defaults.set(!defaults.bool(forKey: "openFullScreen"), forKey: "openFullScreen")
    }

    @objc func showInFinder(_ sender: Any?) {
        guard photos.indices.contains(index) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([photos[index]])
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleThumbnails(_:)): item.state = showStrip ? .on : .off
        case #selector(toggleOpenFullScreen(_:)): item.state = defaults.bool(forKey: "openFullScreen") ? .on : .off
        case #selector(nextPhoto(_:)), #selector(lastPhoto(_:)): return index < photos.count - 1
        case #selector(previousPhoto(_:)), #selector(firstPhoto(_:)): return index > 0
        case #selector(showInFinder(_:)): return !photos.isEmpty
        default: break
        }
        return true
    }

    func windowWillClose(_ notification: Notification) { idleTimer?.invalidate() }
}
