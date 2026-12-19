import AppKit
import UniformTypeIdentifiers

/// The viewer: one window with the photo or video filling it, the thumbnail strip floating over its bottom
/// and arrows at its sides, and a video's controls above the strip. The controls fade away while you look,
/// and come back when the mouse moves.
final class ViewerWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let photoView = PhotoView()
    private let videoView = VideoView()
    private let titleShade = TitleBarShade()
    private let videoBar = VideoBar()
    private var video: VideoPlayback?  // the video showing, playing or not
    private var heldVideo: VideoPlayback?  // the video showing when its slider was taken hold of, till it's let go
    private var barAboveStrip: NSLayoutConstraint?
    private var barAtBottom: NSLayoutConstraint?
    private let strip = ThumbStrip()
    private let back = ArrowButton(next: false)
    private let forward = ArrowButton(next: true)
    private let loader = ImageLoader()
    private var photos: [URL] = []
    private var index = 0
    /// The folder of the photo showing, when Riffle couldn't look in it: macOS hasn't let it, or it's gone.
    private var unreadableFolder: URL?
    private var controlsShown = true
    private var idleTimer: Timer?
    private var placeholderTimer: Timer?
    private var voiceOverWatch: NSKeyValueObservation?
    /// The photo showing's size, for the caption, once it's read; and which version of the file that was.
    private var shownSize: String?
    private var shownVersion: PhotoList.Version?
    /// Which file the photo showing is, kept while it's there to look at, to find it again if it's renamed.
    private var currentFile: PhotoList.Version?
    private var showCount = 0  // photos asked for: only the last one asked for is shown
    /// The folder the photos come from, watched so photos added to it or taken from it show up; and the
    /// photo showing, watched for being written over.
    private var watchedFolder: URL?
    private var watcher: DispatchSourceFileSystemObject?
    private var folderDescriptor: Int32 = -1  // the watched folder, open to be watched: it says where the folder is now
    private var folderInTrash = false  // the watched folder was put in the Trash: it's watched to see it put back
    private var photoWatcher: DispatchSourceFileSystemObject?
    private var listedVersions: [PhotoList.Version?] = []  // of the photos as the folder was last listed
    private var relistTimer: Timer?
    /// The one folder the photos come from, if they do: Undo stays with it.
    private var shownFolder: URL?
    private var stripWidth: NSLayoutConstraint?
    private let defaults = UserDefaults.standard
    private var showStrip: Bool { defaults.bool(forKey: "showThumbnails") }
    /// The strip shows with thumbnails turned on, and while it says why Riffle can see only one photo.
    private var stripWanted: Bool { showStrip || unreadableFolder != nil }
    private var sortOrder: PhotoList.Order {
        PhotoList.Order(rawValue: defaults.string(forKey: "sortOrder") ?? "") ?? .name
    }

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
        // VoiceOver doesn't move the mouse, so while it's on the controls stay; bring them back when it starts.
        voiceOverWatch = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
            DispatchQueue.main.async { self?.wake() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func layOut(in window: NSWindow) {
        let root = ContentView()
        window.contentView = root
        for view in [photoView, videoView, titleShade, strip, back, forward, videoBar] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        videoView.isHidden = true
        videoBar.isHidden = true
        // as wide as it can be up to 480 points, above the strip, or at the bottom while there's no strip
        let barWidth = videoBar.widthAnchor.constraint(equalToConstant: 480)
        barWidth.priority = NSLayoutConstraint.Priority(490)
        barAboveStrip = videoBar.bottomAnchor.constraint(equalTo: strip.topAnchor, constant: -10)
        barAtBottom = videoBar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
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
            videoView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            videoView.topAnchor.constraint(equalTo: root.topAnchor),
            videoView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            // over the title bar: from the top of the window down to where the title bar ends
            titleShade.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            titleShade.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            titleShade.topAnchor.constraint(equalTo: root.topAnchor),
            titleShade.bottomAnchor.constraint(equalTo: (window.contentLayoutGuide as? NSLayoutGuide)?.topAnchor ?? root.topAnchor),
            videoBar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            videoBar.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -48),
            barWidth,
            barAtBottom!,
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
        photoView.onNeedsDetail = { [weak self] in self?.readInFull() }
        photoView.contextMenu = { [weak self] in self.flatMap { $0.menu(forPhotoAt: $0.index) } }
        photoView.onClick = { [weak self] in self?.playOrPause() }
        videoBar.onPlayPause = { [weak self] in self?.playOrPause() }
        videoBar.onSeek = { [weak self] seconds, done in
            guard let self else { return }
            if let held = self.heldVideo, held.url != self.video?.url { return }  // held for another file, gone since
            self.video?.seek(to: seconds, exactly: done)
            self.wake()
        }
        videoBar.onHold = { [weak self] held in
            guard let self else { return }
            if held {
                self.heldVideo = self.video
                self.video?.hold()
            } else {
                // the video held, or the same file shown again; else the bar shows the one showing now
                if self.heldVideo?.url == self.video?.url { self.video?.letGo() } else { self.video?.showTime() }
                self.heldVideo = nil
            }
        }
        videoBar.onMute = { [weak self] in self?.toggleSound() }
        back.onClick = { [weak self] in self?.go(by: -1) }
        forward.onClick = { [weak self] in self?.go(by: 1) }
        strip.onPick = { [weak self] index in
            guard let self else { return }
            self.show(at: index)
            self.window?.makeFirstResponder(self.photoView)
        }
        strip.menuForPhoto = { [weak self] index in self?.menu(forPhotoAt: index) }
        strip.onButton = { [weak self] in self?.chooseFolder(nil) }
        strip.onActivity = { [weak self] in self?.wake() }
    }

    // MARK: Opening

    /// One photo: show it, and every other photo in its folder. Several photos or folders: those photos
    /// and the photos in those folders. A folder: every photo in it.
    func open(_ urls: [URL]) {
        let order = sortOrder
        var list: [URL] = []
        var start: URL?
        var unreadable = false
        var source: URL?  // the one folder the photos come from, if they do
        unreadableFolder = nil
        if urls.count == 1, let url = urls.first, !PhotoList.isFolder(url) {
            let folder = url.deletingLastPathComponent()
            do {
                list = try PhotoList.photos(in: folder, order: order)
                source = folder
            } catch {
                unreadableFolder = folder  // show just this photo, and offer to ask for the folder
            }
            let photo = PhotoList.photo(at: url) ?? url  // opened on purpose: shown even if it isn't recognised
            let path = photo.standardizedFileURL.path
            start = list.first { $0.path == photo.path } ?? list.first { $0.standardizedFileURL.path == path }
                ?? list.first { PhotoList.same($0, photo) }
            if start == nil {
                list = PhotoList.sorted(list + [photo], by: order)
                start = photo
            }
        } else {
            var seen = Set<String>()
            for url in urls {
                var found: [URL] = []
                if PhotoList.isFolder(url) {
                    do {
                        found = try PhotoList.photos(in: url, order: order)
                        if urls.count == 1 { source = url }
                    } catch {
                        unreadable = true
                    }
                } else if let photo = PhotoList.photo(at: url) {
                    found = [photo]
                }
                for photo in found where seen.insert(photo.standardizedFileURL.path).inserted { list.append(photo) }
            }
            if urls.count > 1 { list = PhotoList.sorted(PhotoList.leavingOutLiveClips(list), by: order) }
        }
        // Undo puts photos back among the ones they were taken from, so it's for one folder only.
        let folder = (source ?? unreadableFolder).map(PhotoList.resolved)
        if !(shownFolder.flatMap { old in folder.map { PhotoList.same(old, $0) } } ?? false) {
            window?.undoManager?.removeAllActions(withTarget: self)
        }
        shownFolder = folder
        photos = list
        strip.makesThumbnails = stripWanted  // before it has photos, so none are made with thumbnails turned off
        strip.setPhotos(list, keepingPlace: false)
        stripWidth?.constant = strip.preferredWidth
        watch(source)
        listedVersions = source == nil ? [] : list.map(PhotoList.version)
        relistIfWriting(listedVersions)

        if let window, !window.isVisible {
            showWindow(nil)
            window.makeFirstResponder(photoView)
            if defaults.bool(forKey: "openFullScreen"), !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
        }
        guard !list.isEmpty else {
            let name = urls.count == 1 ? urls[0].lastPathComponent : "these folders"
            showNothing(title: name, message: unreadable && urls.count == 1
                ? "Riffle can't look in “\(name)”. Choose it with File › Open… to let it."
                : "There are no photos in “\(name)”.")
            return
        }
        show(at: start.flatMap { list.firstIndex(of: $0) } ?? 0)
        wake()
    }

    /// No photo to show: say why, and clear what the last photo left behind.
    private func showNothing(title: String, message: String) {
        index = 0
        stopVideo()
        shownVersion = nil  // the photo that was showing, if it comes back, is read again
        watchPhoto(nil)
        window?.title = title
        window?.subtitle = ""
        window?.representedURL = nil
        strip.setCaption("")
        strip.setButton(nil)
        photoView.show(message: message)
        updateControls()
    }

    // MARK: Moving between photos

    func show(at newIndex: Int) {
        guard photos.indices.contains(newIndex) else { return }
        index = newIndex
        shownSize = nil
        shownVersion = nil
        stopVideo()
        let url = photos[newIndex]
        label()

        // Stop reading photos passed on the way here, and read this one before any others.
        let near = neighbours(of: newIndex)
        loader.keepOnly(near)
        placeholderTimer?.invalidate()
        showCount += 1
        let request = showCount
        // the version asked for: if it's saved over while it's read, what's read may be either, and is read again
        let version = PhotoList.version(url)
        if PhotoList.isVideo(url) { return play(url, version: version, request: request, near: near) }
        var arrived = false
        loader.load(url, urgent: true) { [weak self] result in
            arrived = true
            // not if another photo, or this one again, has been asked for since
            guard let self, self.showCount == request, self.isShowing(url) else { return }
            self.placeholderTimer?.invalidate()
            self.shownVersion = version
            switch result {
            case .photo(let photo):
                self.photoView.show(photo)
                self.shownSize = "\(Int(photo.pixels.width)) × \(Int(photo.pixels.height))"
                self.strip.setCaption(self.caption(url))
            case .unreadable:
                self.photoView.show(message: "This photo can't be opened.")
                // not there any more: perhaps its folder, or a folder it's in, was renamed
                if version == nil, self.watchedFolder != nil { self.relistSoon() }
            case .tooBig(let size):
                self.photoView.show(message: "This photo is too big to show: \(Int(size.width)) × \(Int(size.height)) pixels.")
            }
            // Now read the photos either side, so the next one shows at once.
            self.loader.preload(Self.stills(near.dropFirst()))
        }
        guard !arrived else { return }
        // Taking a moment: show its thumbnail meanwhile, rather than the last photo under this one's name.
        placeholderTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            guard let self, self.isShowing(url) else { return }
            let preview = self.strip.preview(for: url)
            self.photoView.showPlaceholder(preview?.image, pixels: preview?.pixels ?? .zero)
        }
    }

    private func isShowing(_ url: URL) -> Bool { photos.indices.contains(index) && photos[index] == url }

    /// Whether the photo or video showing is there to look at: not a message saying why it can't be, nor
    /// a stand-in while it's read.
    private var hasContent: Bool { photoView.hasPhoto || video?.isReady == true }

    /// The photos among `urls`: videos aren't read ahead.
    private static func stills<S: Sequence>(_ urls: S) -> [URL] where S.Element == URL {
        urls.filter { !PhotoList.isVideo($0) }
    }

    /// Plays the video at `url`, the one showing, from the start.
    private func play(_ url: URL, version: PhotoList.Version?, request: Int, near: [URL]) {
        photoView.showPlaceholder(nil, pixels: .zero)  // nothing of the last photo is left under it
        let playback = VideoPlayback(url, bar: videoBar, muted: defaults.bool(forKey: "muteVideos"))
        playback.onReady = { [weak self] size, seconds in
            guard let self, self.showCount == request, self.isShowing(url), let video = self.video else { return }
            self.shownVersion = version
            self.describeVideo(url, size: size, seconds: seconds)
            guard size.width <= 0 || size.height <= 0 else { return }
            // Nothing to see. Sound plays, with a message saying why there's no picture; with no sound, or
            // no length, there's nothing to play.
            guard video.hasSound, seconds.isFinite, seconds > 0 else {
                self.stopVideo()
                self.describeVideo(url, size: .zero, seconds: 0)  // no length for what can't be played
                self.photoView.show(message: "This video can't be played.")
                return self.updateControls()
            }
            self.videoView.isHidden = true
            self.photoView.show(message: video.hasPictureTrack ? "This video's picture can't be shown."
                                                               : "This video has no picture, only sound.")
        }
        playback.onPicture = { [weak self] size in
            // its picture's size came after it was ready to play: it shows after all
            guard let self, self.showCount == request, self.isShowing(url), self.video != nil,
                  self.videoView.isHidden else { return }
            self.photoView.showPlaceholder(nil, pixels: .zero)
            self.videoView.isHidden = false
            self.describeVideo(url, size: size, seconds: self.video?.player.currentItem?.duration.seconds ?? 0)
        }
        playback.onFailed = { [weak self] in
            guard let self, self.showCount == request, self.isShowing(url) else { return }
            self.stopVideo()
            self.shownVersion = version
            self.photoView.show(message: "This video can't be played.")
            self.updateControls()
            // not there any more: perhaps its folder, or a folder it's in, was renamed
            if version == nil, self.watchedFolder != nil { self.relistSoon() }
        }
        video = playback
        videoView.show(playback.player, still: strip.preview(for: url)?.image)
        videoView.isHidden = false
        updateControls()
        loader.preload(Self.stills(near.dropFirst()))
    }

    /// The video's size and length in the caption. A video under a second long is 0:01, not 0:00.
    private func describeVideo(_ url: URL, size: NSSize, seconds: Double) {
        var details = size.width > 0 && size.height > 0 ? ["\(Int(size.width)) × \(Int(size.height))"] : []
        if seconds.isFinite, seconds > 0 { details.append(VideoBar.clock(max(1, seconds))) }
        shownSize = details.isEmpty ? nil : details.joined(separator: "   ·   ")
        strip.setCaption(caption(url))
    }

    /// Stops the video showing, if there is one, and lets go of its file.
    private func stopVideo() {
        guard let video else { return }
        video.stop()
        self.video = nil
        videoView.show(nil, still: nil)
        videoView.isHidden = true
        videoBar.isHidden = true
    }

    /// Plays or pauses the video showing, and shows its controls a while.
    private func playOrPause() {
        guard let video else { return }
        video.playOrPause()
        wake()
    }

    /// Turns the sound of videos off or on, for this video and the ones after it.
    private func toggleSound() {
        let muted = !defaults.bool(forKey: "muteVideos")
        defaults.set(muted, forKey: "muteVideos")
        video?.isMuted = muted
        wake()
    }

    /// The photo at `position` and the ones read ahead of going on from it.
    private func neighbours(of position: Int) -> [URL] {
        [position, position + 1, position - 1, position + 2].filter(photos.indices.contains).map { photos[$0] }
    }

    /// The photo showing stays, now at `position` in a changed list: it isn't read again, so its zoom
    /// stays too. The photos now either side of it are read ahead. One that couldn't be shown is read
    /// again, as what stopped it may have been put right.
    private func stay(at position: Int) {
        guard shownVersion != nil, hasContent else { return show(at: position) }
        index = position
        label()
        photoView.askForDetail()  // zoomed in, perhaps under a new name: read at full size under that one
        let near = neighbours(of: position)
        loader.keepOnly(near)
        loader.preload(Self.stills(near.dropFirst()))
    }

    /// Names the photo at `index` in the title bar and the strip, and says where it is in the list.
    private func label() {
        let url = photos[index]
        window?.title = url.lastPathComponent
        window?.subtitle = position
        window?.representedURL = url
        strip.show(index, caption: caption(url))
        strip.setButton(unreadableFolder == nil ? nil : "Choose Folder…")
        updateControls()
        currentFile = PhotoList.version(url)
        watchPhoto(url)
    }

    private var position: String { "\(index + 1) of \(photos.count)" }

    /// The photo is zoomed in past what was read of it, which was the size of the screen: read all of it.
    private func readInFull() {
        guard photos.indices.contains(index), let version = shownVersion else { return }
        let url = photos[index]
        loader.load(url, detailed: true, urgent: true) { [weak self] result in
            // not over another version of the photo, shown since this one was asked for
            guard let self, self.isShowing(url), self.shownVersion == version, case .photo(let photo) = result
            else { return }
            self.photoView.showDetail(photo)
        }
    }

    /// The photo's name, where it is in the list and its size; or, when Riffle can see only this photo,
    /// why not.
    private func caption(_ url: URL) -> String {
        if let folder = unreadableFolder { return "Riffle can't see the other photos in “\(folder.lastPathComponent)”" }
        return [url.lastPathComponent, position, shownSize].compactMap { $0 }.joined(separator: "   ·   ")
    }

    // MARK: Watching the folder

    /// Watches `folder` for photos being added, deleted, renamed or saved over, and for the folder itself
    /// being renamed, moved or deleted; nil stops watching.
    private func watch(_ folder: URL?) {
        watcher?.cancel()
        watcher = nil
        folderDescriptor = -1
        folderInTrash = false
        relistTimer?.invalidate()
        watchedFolder = folder.map(PhotoList.resolved)
        guard let folder = watchedFolder else { return }
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, self.watcher === source else { return }
            if source.data.contains(.rename) { self.folderMoved() }
            if self.watcher === source { self.relistSoon() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
        folderDescriptor = descriptor
    }

    /// Watches the photo showing for being written over where it is, which its folder doesn't tell of;
    /// and, with no folder watched, for being renamed or moved.
    private func watchPhoto(_ url: URL?) {
        photoWatcher?.cancel()
        photoWatcher = nil
        guard let url else { return }
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .attrib, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, self.photoWatcher === source else { return }
            let events = source.data
            // Reading a file changes when it was last read, which macOS tells of as a change to it: Riffle's
            // own reads of the photo don't count, nor does a change to who may read it, while the file
            // and its contents are the same.
            if events == .attrib, PhotoList.version(url) == self.currentFile { return }
            if events.contains(.rename), self.watchedFolder == nil { self.photoMoved(descriptor, from: url) }
            self.relistSoon()
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        photoWatcher = source
    }

    /// With no folder watched, the photo showing was renamed or moved: it's followed there, unless it went
    /// to the Trash; then it's taken out of the list, as from a watched folder.
    private func photoMoved(_ descriptor: Int32, from url: URL) {
        guard isShowing(url) else { return }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) != -1 else { return }
        let now = URL(fileURLWithPath: String(cString: path))
        guard now.path != url.path else { return }
        if PhotoList.inTrash(now), !PhotoList.inTrash(url) { return remove(url) }
        let list = PhotoList.sorted(photos.filter { $0 != url && $0.path != now.path } + [now], by: sortOrder)
        photos = list
        strip.setPhotos(list, keepingPlace: true)
        stripWidth?.constant = strip.preferredWidth
        stay(at: list.firstIndex(of: now) ?? 0)
    }

    /// Changes come in bursts, such as a file being saved: look once they've settled.
    private func relistSoon(after delay: TimeInterval = 0.5) {
        relistTimer?.invalidate()
        relistTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in self?.relist() }
    }

    /// The folder was renamed or moved, or a folder it's in was: it's watched where it is now, and Undo
    /// goes with it. If that's the Trash, nothing shows until it's put back. Whether it's somewhere else
    /// now, other than the Trash.
    @discardableResult
    private func folderMoved() -> Bool {
        guard let old = watchedFolder, folderDescriptor >= 0 else { return false }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(folderDescriptor, F_GETPATH, &path) != -1 else { return false }
        let now = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        guard now.path != old.path else { return false }
        watchedFolder = now
        shownFolder = now
        if PhotoList.inTrash(now), !PhotoList.inTrash(old) {
            folderGone(old, trashed: true)
            return false
        }
        if folderInTrash, !PhotoList.inTrash(now) { folderInTrash = false }  // put back
        return !folderInTrash
    }

    /// The folder was deleted or put in the Trash: there's nothing left to show. One in the Trash is still
    /// watched, to show its photos again if it's put back.
    private func folderGone(_ folder: URL, trashed: Bool) {
        if trashed { folderInTrash = true } else { watch(nil) }
        window?.undoManager?.removeAllActions(withTarget: self)
        photos = []
        listedVersions = []
        strip.setPhotos([], keepingPlace: false)
        stripWidth?.constant = strip.preferredWidth
        let name = folder.lastPathComponent
        showNothing(title: name, message: trashed ? "“\(name)” was moved to the Trash." : "“\(name)” isn't there any more.")
    }

    /// Lists the watched folder again. The photo showing stays showing, unless it's gone (then the one after
    /// it shows) or it changed (then it's read again). With no folder watched, only the photo showing is
    /// looked at.
    private func relist() {
        guard let folder = watchedFolder else { return recheckCurrent() }
        if folderInTrash {  // nothing shows until it's put back
            if !FileManager.default.fileExists(atPath: folder.path) { folderGone(folder, trashed: false) }
            return
        }
        let order = sortOrder
        guard var list = try? PhotoList.photos(in: folder, order: order) else {
            if !FileManager.default.fileExists(atPath: folder.path) {
                // Moved along with a folder it's in, which its own watcher isn't told of: look there.
                if folderMoved() { return relist() }
                if !folderInTrash { folderGone(folder, trashed: false) }
            }
            return  // can't be looked in just now: what's showing stays
        }
        var versions = list.map(PhotoList.version)
        relistIfWriting(versions)
        guard list != photos || versions != listedVersions else {
            // Nothing new. Thumbnails that couldn't be made are tried again, and so is the photo showing
            // if it couldn't be shown, as what stopped them may have been put right.
            strip.refresh()
            if shownVersion != nil, !hasContent, photos.indices.contains(index) { show(at: index) }
            return
        }
        listedVersions = versions

        let current = photos.indices.contains(index) ? photos[index] : nil
        // the photo showing, where it is now: under the same name, or renamed
        var position = current.flatMap { list.firstIndex(of: $0) }
        if position == nil, let file = currentFile {
            position = versions.firstIndex { $0?.sameFile(as: file) == true }
        }
        if position == nil, let current, let file = currentFile, PhotoList.version(current)?.sameFile(as: file) == true {
            // opened on purpose, though not recognised as a photo
            list = PhotoList.sorted(list + [current], by: order)
            position = list.firstIndex(of: current)
            versions = list.map(PhotoList.version)
        }
        let hadPhotos = !photos.isEmpty
        photos = list
        strip.setPhotos(list, keepingPlace: true)  // thumbnails of photos that changed are made again
        stripWidth?.constant = strip.preferredWidth
        guard !list.isEmpty else {
            // the last ones have gone; if there were none already, what it says stays
            if hadPhotos { showNothing(title: folder.lastPathComponent, message: "There are no photos in “\(folder.lastPathComponent)”.") }
            return
        }
        if let position, let shown = shownVersion, versions[position] == shown {
            stay(at: position)  // the same photo, perhaps renamed or somewhere else in the list
        } else {
            show(at: position ?? min(index, list.count - 1))
        }
    }

    /// A photo changed in the last moment may still be being written, which the folder doesn't tell of:
    /// look again in a second, until they've all stayed the same for a few.
    private func relistIfWriting(_ versions: [PhotoList.Version?]) {
        let now = Date()
        if versions.contains(where: { $0.map { abs($0.modified.timeIntervalSince(now)) < 3 } == true }) {
            relistSoon(after: 1)
        }
    }

    /// Reads the photo showing again if it has changed, for photos that aren't in a watched folder. One
    /// that isn't where it was any more stays as it is.
    private func recheckCurrent() {
        guard photos.indices.contains(index), let shown = shownVersion else { return }
        let version = PhotoList.version(photos[index])
        guard version != shown else { return }
        if watchedFolder != nil {
            relistSoon()
        } else if version != nil {
            show(at: index)
        }
    }

    func go(by step: Int) {
        let target = max(0, min(photos.count - 1, index + step))
        if target != index { show(at: target) }
    }

    // MARK: A folder Riffle can't look in

    /// Asks for the folder with an Open panel. Choosing it there is the user's say-so, which lets Riffle in.
    @objc func chooseFolder(_ sender: Any?) {
        guard let window, let folder = unreadableFolder else { return }
        let current = photos.indices.contains(index) ? photos[index] : nil
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Show Photos"
        panel.message = "Choose “\(folder.lastPathComponent)” to swipe through all its photos."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let chosen = panel.url else { return }
            if let current, PhotoList.same(chosen, folder) {
                self.open([current])  // the same photo, now with the rest of its folder
                if self.unreadableFolder != nil { self.explainFolderAccess(folder) }
            } else {
                self.open([chosen])
            }
        }
    }

    private func explainFolderAccess(_ folder: URL) {
        let alert = NSAlert()
        alert.messageText = "Riffle still can't see the photos in “\(folder.lastPathComponent)”."
        alert.informativeText = "Turn on Riffle in System Settings › Privacy & Security › Files & Folders, then open the photo again."
        alert.addButton(withTitle: "Open Privacy Settings")
        alert.addButton(withTitle: "OK")
        let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        present(alert) { response in
            if response == .alertFirstButtonReturn, let settings { NSWorkspace.shared.open(settings) }
        }
    }

    // MARK: Controls that fade

    private func updateControls() {
        strip.makesThumbnails = stripWanted
        let stripShows = stripWanted && !photos.isEmpty
        strip.isHidden = !(controlsShown && stripShows)
        back.isHidden = !(controlsShown && index > 0)
        forward.isHidden = !(controlsShown && index < photos.count - 1)
        videoBar.isHidden = !(controlsShown && video != nil)
        if barAboveStrip?.isActive != stripShows {  // one off before the other goes on
            (stripShows ? barAtBottom : barAboveStrip)?.isActive = false
            (stripShows ? barAboveStrip : barAtBottom)?.isActive = true
        }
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
        guard let window, let root = window.contentView, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        let mouse = root.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if [strip, back, forward, videoBar].contains(where: { !$0.isHidden && $0.frame.contains(mouse) }) {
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
            for view in [strip, back, forward, videoBar] as [NSView] { view.animator().alphaValue = alpha }
        }, completionHandler: done)
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let key = event.charactersIgnoringModifiers?.unicodeScalars.first.map({ Int($0.value) }) else { return false }
        switch key {
        case NSRightArrowFunctionKey, NSDownArrowFunctionKey, NSPageDownFunctionKey: go(by: 1)
        case NSLeftArrowFunctionKey, NSUpArrowFunctionKey, NSPageUpFunctionKey: go(by: -1)
        case NSHomeFunctionKey: go(by: -index)  // not shown again if it's the one showing: a video would start over
        case NSEndFunctionKey: go(by: photos.count - 1 - index)
        case 0x20:  // space: plays or pauses a video; otherwise the next photo, or with Shift the one before
            if video != nil, !event.modifierFlags.contains(.shift) {
                if !event.isARepeat { playOrPause() }  // held down: once
            } else {
                go(by: event.modifierFlags.contains(.shift) ? -1 : 1)
            }
        case 0x1B:  // Esc
            guard let window, window.styleMask.contains(.fullScreen) else { return false }
            window.toggleFullScreen(nil)
        case 0x66: window?.toggleFullScreen(nil)  // f
        case 0x74: toggleThumbnails(nil)          // t
        default: return false
        }
        return true
    }

    // MARK: What you can do with a photo: the right-click menu, and the File and Edit menus

    /// The menu for a right-click on the photo, or on a thumbnail.
    private func menu(forPhotoAt position: Int) -> NSMenu? {
        guard photos.indices.contains(position) else { return nil }
        let url = photos[position]
        let menu = NSMenu()
        menu.addItem(openWithItem(for: url))
        menu.addItem(.separator())
        var commands = [("Copy", #selector(copyPhoto(_:))), ("Share…", #selector(sharePhoto(_:))),
                        ("Show in Finder", #selector(showInFinder(_:)))]
        if !PhotoList.isVideo(url) { commands.append(("Set Desktop Picture", #selector(setDesktopPicture(_:)))) }
        for (title, action) in commands {
            menu.addItem(item(title, action, for: url))
        }
        menu.addItem(.separator())
        menu.addItem(item("Move to Trash", #selector(moveToTrash(_:)), for: url))
        return menu
    }

    private func item(_ title: String, _ action: Selector, for url: URL) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }

    /// Open With, listing the apps that can open the photo, the usual one first.
    private func openWithItem(for url: URL) -> NSMenuItem {
        let holder = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let workspace = NSWorkspace.shared
        let preferred = workspace.urlForApplication(toOpen: url)
        var seen: Set<String> = [Bundle.main.bundleIdentifier ?? ""]  // not Riffle itself
        var apps: [(name: String, url: URL)] = []
        for app in ([preferred].compactMap { $0 } + workspace.urlsForApplications(toOpen: url)) {
            let id = Bundle(url: app)?.bundleIdentifier ?? app.path
            guard seen.insert(id).inserted else { continue }  // each app once, wherever its copies are
            apps.append((FileManager.default.displayName(atPath: app.path), app))
        }
        let first = apps.first.flatMap { $0.url == preferred ? [$0] : nil } ?? []
        let rest = apps.dropFirst(first.count).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (number, app) in (first + rest).enumerated() {
            let entry = NSMenuItem(title: app.name, action: #selector(openWithApp(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = [url, app.url]
            let icon = workspace.icon(forFile: app.url.path)
            icon.size = NSSize(width: 16, height: 16)
            entry.image = icon
            submenu.addItem(entry)
            if number == 0, !first.isEmpty, !rest.isEmpty { submenu.addItem(.separator()) }
        }
        if submenu.items.isEmpty {
            submenu.addItem(NSMenuItem(title: "No Other Apps", action: nil, keyEquivalent: ""))
        }
        holder.submenu = submenu
        return holder
    }

    /// The photo a command is for: the one right-clicked, or else the one showing.
    private func photo(for sender: Any?) -> URL? {
        if let url = (sender as? NSMenuItem)?.representedObject as? URL { return url }
        return photos.indices.contains(index) ? photos[index] : nil
    }

    @objc func openWithApp(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [URL], pair.count == 2 else { return }
        NSWorkspace.shared.open([pair[0]], withApplicationAt: pair[1], configuration: NSWorkspace.OpenConfiguration())
    }

    /// Copies the photo both as a file, for pasting in Finder or attaching to a message, and as a
    /// picture, for pasting into a document. Videos, camera RAW files and very big files go as a file only.
    @objc func copyPhoto(_ sender: Any?) {
        guard let url = photo(for: sender) else { return }
        Self.copy(url, to: .general)
    }

    static func copy(_ url: URL, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        let file = url.resolvingSymlinksInPath()  // a link's own size and kind say nothing of its file's
        let values = try? file.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        if let type = values?.contentType, !type.conforms(to: .rawImage), !type.conforms(to: .movie),
           !PhotoList.isVideo(url), !PhotoList.isVideo(file), (values?.fileSize ?? .max) <= 64 << 20,
           let data = try? Data(contentsOf: file) {
            item.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    @objc func sharePhoto(_ sender: Any?) {
        guard let url = photo(for: sender), let window else { return }
        // from where the mouse is: on the photo, or on the thumbnail that was right-clicked
        let point = photoView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let anchor = photoView.bounds.contains(point) ? NSRect(x: point.x, y: point.y, width: 1, height: 1)
            : NSRect(x: photoView.bounds.midX, y: photoView.bounds.midY, width: 1, height: 1)
        NSSharingServicePicker(items: [url]).show(relativeTo: anchor, of: photoView, preferredEdge: .minY)
    }

    @objc func showInFinder(_ sender: Any?) {
        guard let url = photo(for: sender) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func setDesktopPicture(_ sender: Any?) {
        guard let url = photo(for: sender) else { return }
        do {
            for screen in NSScreen.screens {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            }
        } catch {
            complain("Riffle couldn't make “\(url.lastPathComponent)” the desktop picture.", error)
        }
    }

    @objc func moveToTrash(_ sender: Any?) {
        // ⌘⌫ held down repeats: that mustn't trash the photos after this one as well
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        guard let url = photo(for: sender) else { return }
        trash(url)
    }

    /// Moves a photo to the Trash and takes it out of the list. Edit › Undo puts it back. A Live Photo's
    /// clip, which isn't listed, goes with it, so it doesn't turn up on its own as a video; if it can't go,
    /// Riffle says so.
    private func trash(_ url: URL) {
        let clip = PhotoList.liveClip(of: url).flatMap { clip in
            // not one that's listed, as it was opened on its own: that one stays
            photos.contains { $0.lastPathComponent.lowercased() == clip.lastPathComponent.lowercased() && PhotoList.same($0, clip) }
                ? nil : clip
        }
        var trashed: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
        } catch {
            return complain("Riffle couldn't move “\(url.lastPathComponent)” to the Trash.", error)
        }
        var trashedClip: NSURL?
        if let clip {
            do {
                try FileManager.default.trashItem(at: clip, resultingItemURL: &trashedClip)
            } catch {
                // the photo has gone, but its video stays, and now shows on its own
                complain("Riffle couldn't move “\(clip.lastPathComponent)”, the video of the Live Photo, to the Trash.", error)
            }
        }
        remove(url)
        guard let trashed = trashed as URL? else { return }
        let folder = shownFolder
        // the clip in the Trash, and its name
        let clipBack = (trashedClip as URL?).flatMap { from in clip.map { (from, $0.lastPathComponent) } }
        window?.undoManager?.registerUndo(withTarget: self) { controller in
            controller.putBack(trashed, as: url, from: folder, clip: clipBack)
        }
        window?.undoManager?.setActionName("Move to Trash")
    }

    /// Puts a photo back where it was taken from: in `folder`, the folder the photos came from then, even
    /// if that has been renamed or moved since. A Live Photo's `clip`, from the Trash, goes back beside it.
    private func putBack(_ trashed: URL, as original: URL, from folder: URL?, clip: (trashed: URL, name: String)? = nil) {
        var destination = original
        if let folder, let now = shownFolder, now.path != folder.path,
           original.deletingLastPathComponent().path == folder.path {
            destination = now.appendingPathComponent(original.lastPathComponent)
        }
        do {
            try FileManager.default.moveItem(at: trashed, to: destination)
        } catch {
            // Put back some other way meanwhile, as by Finder's Put Back: its video goes back beside it, if
            // what's there now is that photo. Otherwise the video stays in the Trash, and the message says so.
            if let clip, !FileManager.default.fileExists(atPath: trashed.path),
               FileManager.default.fileExists(atPath: destination.path), PhotoList.madeTogether(destination, clip.trashed) {
                try? FileManager.default.moveItem(at: clip.trashed,
                                                  to: destination.deletingLastPathComponent().appendingPathComponent(clip.name))
            }
            let video = clip.flatMap { FileManager.default.fileExists(atPath: $0.trashed.path) ? " or its video, “\($0.name)”," : nil } ?? ""
            return complain("Riffle couldn't put “\(original.lastPathComponent)”\(video) back.", error)
        }
        if let clip {
            let home = destination.deletingLastPathComponent().appendingPathComponent(clip.name)
            do {
                try FileManager.default.moveItem(at: clip.trashed, to: home)
            } catch where !FileManager.default.fileExists(atPath: clip.trashed.path)
                            && FileManager.default.fileExists(atPath: home.path) {
                // put back some other way meanwhile, as by Finder's Put Back
            } catch {
                complain("Riffle couldn't put “\(clip.name)”, the video of the Live Photo, back.", error)
            }
        }
        photos = PhotoList.sorted(photos + [destination], by: sortOrder)
        strip.setPhotos(photos, keepingPlace: true)
        stripWidth?.constant = strip.preferredWidth
        show(at: photos.firstIndex(of: destination) ?? 0)
        window?.undoManager?.registerUndo(withTarget: self) { controller in controller.trash(destination) }
        window?.undoManager?.setActionName("Move to Trash")
    }

    /// Takes a photo out of the list, keeping the one showing, or moving on to the next if it was that one.
    private func remove(_ url: URL) {
        guard let position = photos.firstIndex(of: url) else { return }
        let current = photos.indices.contains(index) ? photos[index] : nil
        photos.remove(at: position)
        strip.setPhotos(photos, keepingPlace: true)
        stripWidth?.constant = strip.preferredWidth
        guard !photos.isEmpty else {
            return showNothing(title: url.deletingLastPathComponent().lastPathComponent, message: "No photos left here.")
        }
        if let current, current != url, let now = photos.firstIndex(of: current) {
            stay(at: now)  // another photo went: this one stays as it is, zoomed in or not
        } else {
            show(at: min(position, photos.count - 1))
        }
    }

    private func complain(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = error.localizedDescription
        present(alert)
    }

    private func present(_ alert: NSAlert, then done: ((NSApplication.ModalResponse) -> Void)? = nil) {
        if let window {
            alert.beginSheetModal(for: window) { done?($0) }
        } else {
            done?(alert.runModal())
        }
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

    /// View › Sort By: puts the photos in another order, staying on the one showing.
    @objc func sortPhotos(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let order = PhotoList.Order(rawValue: raw) else { return }
        defaults.set(order.rawValue, forKey: "sortOrder")
        guard photos.indices.contains(index) else { return }
        let current = photos[index]
        photos = PhotoList.sorted(photos, by: order)
        strip.setPhotos(photos, keepingPlace: false)
        stay(at: photos.firstIndex(of: current) ?? 0)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleThumbnails(_:)): item.state = showStrip ? .on : .off
        case #selector(toggleOpenFullScreen(_:)): item.state = defaults.bool(forKey: "openFullScreen") ? .on : .off
        case #selector(sortPhotos(_:)): item.state = item.representedObject as? String == sortOrder.rawValue ? .on : .off
        case #selector(nextPhoto(_:)), #selector(lastPhoto(_:)): return index < photos.count - 1
        case #selector(previousPhoto(_:)), #selector(firstPhoto(_:)): return index > 0
        case #selector(showInFinder(_:)), #selector(copyPhoto(_:)), #selector(sharePhoto(_:)),
             #selector(moveToTrash(_:)):
            return photo(for: item) != nil
        case #selector(setDesktopPicture(_:)): return photo(for: item).map { !PhotoList.isVideo($0) } ?? false
        case #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomToFit(_:)): return photoView.hasPhoto
        default: break
        }
        return true
    }

    /// Back from another app, where the photo may have been edited: show what's there now. A photo that
    /// couldn't be shown is read again, as what stopped it may have been put right meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        if shownVersion != nil, !hasContent, photos.indices.contains(index) {
            show(at: index)
        } else {
            recheckCurrent()
        }
        strip.refresh()
    }

    func windowWillEnterFullScreen(_ notification: Notification) { titleShade.clear() }

    // The title bar came back, or the window changed under the pointer: dark if the pointer is on the title bar.
    func windowDidExitFullScreen(_ notification: Notification) { titleShade.sync() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { titleShade.sync() }
    func windowDidResize(_ notification: Notification) { titleShade.sync() }
    func windowDidMove(_ notification: Notification) { titleShade.sync() }
    func windowDidDeminiaturize(_ notification: Notification) { titleShade.sync() }

    func windowWillClose(_ notification: Notification) {
        stopVideo()
        idleTimer?.invalidate()
        placeholderTimer?.invalidate()
        watch(nil)
        watchPhoto(nil)
    }
}
