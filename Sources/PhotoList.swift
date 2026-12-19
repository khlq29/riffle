import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Which files are photos and videos, and in what order to show them.
enum PhotoList {
    /// The kinds of image macOS can open: JPEG, PNG, HEIC, GIF, TIFF, WebP, camera RAW and more.
    static let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
    /// Their file name extensions. Finder doesn't always type a file the way the code that reads it does:
    /// it calls an Olympus .orf "com.olympus.raw-image", which isn't one of the kinds above.
    static let readableExtensions = Set(readable.compactMap { UTType($0) }
        .flatMap { $0.tags[.filenameExtension] ?? [] }.map { $0.lowercased() })
    /// Videos macOS plays itself, which show among the photos: QuickTime and MPEG-4 movies, as phones and
    /// most cameras make them, and 3GPP. Not AVI or MKV, which macOS doesn't play.
    static let videoKinds = ["com.apple.quicktime-movie", "public.mpeg-4", "com.apple.m4v-video", "public.3gpp",
                             "public.3gpp2"].compactMap { UTType($0) }
    static let videoExtensions = Set(videoKinds.flatMap { $0.tags[.filenameExtension] ?? [] }.map { $0.lowercased() })

    /// Whether `url` is a video, going by its name, as macOS does.
    static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }

    /// The orders Riffle can show a folder in. Dates put the newest first, as Finder does.
    enum Order: String, CaseIterable {
        case name, dateAdded, dateModified, dateCreated

        var title: String {
            switch self {
            case .name: return "Name"
            case .dateAdded: return "Date Added"
            case .dateModified: return "Date Modified"
            case .dateCreated: return "Date Created"
            }
        }

        var key: URLResourceKey? {
            switch self {
            case .name: return nil
            case .dateAdded: return .addedToDirectoryDateKey
            case .dateModified: return .contentModificationDateKey
            case .dateCreated: return .creationDateKey
            }
        }
    }

    /// Read with each file in a folder, so deciding and sorting needn't look at the disk again.
    private static let keys: [URLResourceKey] = [
        .contentTypeKey, .isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey,
        .addedToDirectoryDateKey, .contentModificationDateKey, .creationDateKey, .fileResourceIdentifierKey,
    ]

    /// The photo or video at `url`, or nil if it isn't one. A Finder alias gives the one it points to; a symbolic
    /// link stays as it is, since macOS follows it when reading, unless its name says photo and its file is a
    /// video, or the other way round: it would be shown as what its name says, so it isn't one. `listing` a
    /// folder, an alias to a photo in the Trash is left out: it follows the photo there when it's put in the
    /// Trash.
    static func photo(at url: URL, listing: Bool = false) -> URL? {
        guard let link = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey]) else { return nil }
        var file = url
        if link.isAliasFile == true, link.isSymbolicLink != true {
            guard let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) else {
                return nil
            }
            if listing, inTrash(target) { return nil }
            file = target
        }
        let real = link.isSymbolicLink == true ? file.resolvingSymlinksInPath() : file
        guard isVideo(real) == isVideo(file) else { return nil }
        guard let values = try? real.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        if isVideo(real) { return file }
        if let type = values.contentType, readable.contains(type.identifier) { return file }
        return readableExtensions.contains(real.pathExtension.lowercased()) ? file : nil
    }

    static func isPhoto(_ url: URL) -> Bool { photo(at: url) != nil }

    /// Whether `url` is a folder, or a link or alias to one.
    static func isFolder(_ url: URL) -> Bool {
        let target = (try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])) ?? url
        return (try? target.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            && (try? target.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    /// Every photo and video in a folder, in `order`. Throws if the folder can't be read, for example
    /// when macOS hasn't let Riffle look in it.
    static func photos(in folder: URL, order: Order) throws -> [URL] {
        let items = try FileManager.default.contentsOfDirectory(
            at: resolved(folder), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        // Each photo once, though an alias to it is there as well. The folder's own files and the photos
        // its aliases point to all come with whole paths, links followed, so the same photo has the same path.
        var seen = Set<String>()
        let photos = items.compactMap { photo(at: $0, listing: true) }.filter { seen.insert($0.path).inserted }
        return sorted(leavingOutLiveClips(photos), by: order)
    }

    /// A Live Photo saved from an iPhone is a photo and a short QuickTime video with the same name in the
    /// same folder: it shows once, as the photo. A video beside an alias to a photo of its name elsewhere
    /// still shows.
    static func leavingOutLiveClips(_ urls: [URL]) -> [URL] {
        let stills = Set(urls.filter { !isVideo($0) }.map(stem))
        return urls.filter { !($0.pathExtension.lowercased() == "mov" && stills.contains(stem($0))) }
    }

    /// The file's whole path without its extension, however its letters are cased.
    private static func stem(_ url: URL) -> String { url.deletingPathExtension().path.lowercased() }

    /// The clip of the Live Photo whose photo is at `still`: the QuickTime video of the same name beside it,
    /// made with it, which isn't listed. Nil if there's none, if it can't be told that the two were made
    /// together, or if another photo of that name keeps the clip out of the list.
    static func liveClip(of still: URL) -> URL? {
        // most photos aren't Live Photos: they say so before the folder is looked through
        guard !isVideo(still), let made = liveIdentifier(ofPhoto: still),
              let items = try? FileManager.default.contentsOfDirectory(
                at: still.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return nil }
        let others = items.filter { stem($0) == stem(still) && $0.lastPathComponent != still.lastPathComponent }
        guard let clip = others.first(where: { $0.pathExtension.lowercased() == "mov" }),
              !others.contains(where: { !isVideo($0) && isPhoto($0) }),
              liveIdentifier(ofClip: clip) == made else { return nil }
        return clip
    }

    /// Whether the photo at `still` and the clip at `clip` were made together, as a Live Photo's are.
    static func madeTogether(_ still: URL, _ clip: URL) -> Bool {
        guard let made = liveIdentifier(ofPhoto: still) else { return false }
        return liveIdentifier(ofClip: clip) == made
    }

    /// What a Live Photo's photo and clip were both marked with when they were made, as the photo says it:
    /// in Apple's maker note.
    private static func liveIdentifier(ofPhoto url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let apple = properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any],
              let made = apple["17"] as? String, !made.isEmpty else { return nil }
        return made
    }

    /// The same, as the clip says it: in its QuickTime metadata. Nil if it doesn't, or if reading that takes
    /// more than a second.
    private static func liveIdentifier(ofClip url: URL) -> String? {
        let found = Found()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if let items = try? await AVURLAsset(url: url).loadMetadata(for: .quickTimeMetadata),
               let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .quickTimeMetadataContentIdentifier).first {
                found.value = try? await item.load(.stringValue)
            }
            done.signal()
        }
        guard done.wait(timeout: .now() + 1) == .success, let made = found.value, !made.isEmpty else { return nil }
        return made
    }

    private final class Found: @unchecked Sendable {
        var value: String?  // set before the semaphore is signalled, read after it's waited on
    }

    /// Whether `url` is in the Trash: the user's own, or the one on another disk.
    static func inTrash(_ url: URL) -> Bool {
        var relation = FileManager.URLRelationship.other
        if (try? FileManager.default.getRelationship(&relation, of: .trashDirectory, in: .userDomainMask,
                                                     toItemAt: url)) != nil, relation == .contains { return true }
        return url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// The folder itself, when `folder` is an alias or a link to it.
    static func resolved(_ folder: URL) -> URL {
        let target = (try? URL(resolvingAliasFileAt: folder, options: [.withoutUI, .withoutMounting])) ?? folder
        return target.resolvingSymlinksInPath()
    }

    /// Name order is the order Finder lists by name in (2 before 10). Dates put the newest first; photos
    /// with the same date, or none, go by name.
    static func sorted(_ urls: [URL], by order: Order) -> [URL] {
        let byName: (URL, URL) -> Bool = {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        guard let key = order.key else { return urls.sorted(by: byName) }
        let dated = urls.map { url in
            (url, (try? url.resourceValues(forKeys: [key]))?.allValues[key] as? Date ?? .distantPast)
        }
        return dated.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : byName($0.0, $1.0) }.map(\.0)
    }

    /// Whether two URLs are the same file, however their paths are spelled.
    static func same(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL.path == b.standardizedFileURL.path { return true }
        guard let one = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let other = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return one.isEqual(other)
    }

    /// Which file is at a path, and which version of it.
    struct Version: Equatable {
        let device: Int32
        let inode: UInt64  // the file's number on its disk, which stays when it's renamed or moved
        let seconds: Int   // when it last changed
        let nanoseconds: Int
        let size: Int64

        /// The same file, though perhaps changed since.
        func sameFile(as other: Version) -> Bool { device == other.device && inode == other.inode }
        var modified: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1e9) }
        var key: String { "\(device):\(inode)|\(seconds).\(nanoseconds)|\(size)" }
    }

    /// Nil if there's no file there, or it can't be looked at.
    static func version(_ url: URL) -> Version? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Version(device: info.st_dev, inode: info.st_ino, seconds: info.st_mtimespec.tv_sec,
                       nanoseconds: info.st_mtimespec.tv_nsec, size: info.st_size)
    }

    /// What a photo's decoded copy is kept under: the file, which file is there now, and when it last
    /// changed and how big it is, so a photo that was edited or replaced is read again.
    static func cacheKey(_ url: URL) -> NSString {
        guard let version = version(url) else { return url.path as NSString }
        return "\(url.path)|\(version.key)" as NSString
    }
}

/// Reads photos off the main thread, and keeps the last few, so going back and forth is instant. A photo
/// is read at the size of the biggest screen, which is all it needs while it fits the window; zooming in
/// past that reads it again at full size. The photo showing, and reading it at full size, have two lanes
/// of their own, so photos read ahead never hold them up.
final class ImageLoader {
    struct Photo {
        let image: NSImage
        let animated: Bool  // a GIF with several frames, which plays
        let pixels: NSSize  // the photo's whole size, turned the way the camera was held
        let detailed: Bool  // read as big as it will be: at full size, not shrunk to the screen
        let cost: Int       // bytes of memory it takes
    }

    enum Result {
        case photo(Photo)
        case unreadable
        case tooBig(NSSize)  // the size the file says it is
    }

    /// The most pixels Riffle reads from a JPEG or HEIC file, which can be read at the size of the screen
    /// without the whole picture in memory. A small file can say it is far bigger than this, and reading
    /// it whole would take all the Mac's memory.
    static let pixelLimit = 300_000_000.0
    /// The most pixels read from other kinds of file, and from any file for zooming in, at 8 bits a color;
    /// half of it with more bits a color, for zooming in. Reading takes up to three times the photo's final
    /// size, so a Mac with less memory reads less: shown shrunk when zoomed in, or not at all.
    static let detailLimit = min(pixelLimit, Double(ProcessInfo.processInfo.physicalMemory) / 64)
    /// The most pixels read from a floating point image, such as EXR or Radiance HDR. macOS reads them at
    /// four times the memory, and whole whatever size is asked for, so a Mac reads a quarter as many of
    /// them for its memory: a pixel for every 256 bytes.
    static let floatLimit = min(pixelLimit, Double(ProcessInfo.processInfo.physicalMemory) / 256)
    /// GIFs and Radiance HDR images bigger than this aren't read at all: macOS keeps a whole picture of
    /// each one it reads in memory, even when Riffle asks for a small copy and lets go of it.
    static let gifLimit = 50_000_000.0
    /// GIFs bigger than this show still: AppKit draws each frame of a playing GIF on the main thread.
    static let animationLimit = 6_000_000.0
    /// Kinds of file macOS reads whole, whatever size is asked for, at up to 50 bytes a pixel: camera RAW,
    /// unless it has a big enough preview in it, high dynamic range images and Targa. Floating point images
    /// of any kind, such as 32-bit TIFF, are read whole too. Only one of them is read at a time, by the
    /// viewer and the strip together.
    private static let heavyKinds = ["public.camera-raw-image", "com.ilm.openexr-image", "public.radiance",
                                     "com.truevision.tga-image"].compactMap { UTType($0) }
    private static let heavyReads = Turns()

    /// How soon a read gets its turn at the files read whole.
    enum Priority: Int {
        case thumbnail, ahead, showing  // a thumbnail, a photo read ahead, and the photo showing
    }

    /// A read's place in line for the files read whole. Until the read begins, the main thread can move
    /// it up or down the line, or take it out.
    final class Ticket {
        fileprivate enum State { case waiting, reading, dropped, over }
        // guarded by the lock of the line
        fileprivate var priority: Priority
        fileprivate var state = State.waiting
        /// Whether the read is no longer wanted, for reads stopped by cancelling their work: thumbnails.
        fileprivate let cancelled: () -> Bool

        init(_ priority: Priority, cancelled: @escaping () -> Bool = { false }) {
            self.priority = priority
            self.cancelled = cancelled
        }
    }

    /// Turns at reading a file whole: one read at a time, and of the reads waiting, the one with the
    /// highest priority goes next. A read no longer wanted leaves the line at once.
    private final class Turns {
        private let condition = NSCondition()
        private var busy = false
        private var line: [Ticket] = []

        /// Puts a read in line before it has started, so that reads coming to the turn meanwhile don't go
        /// ahead of it.
        func reserve(_ ticket: Ticket) {
            condition.lock()
            if ticket.state == .waiting, !line.contains(where: { $0 === ticket }) { line.append(ticket) }
            condition.unlock()
        }

        /// Waits for the turn. False, and no turn, if the read is taken out of line first.
        func take(_ ticket: Ticket) -> Bool {
            condition.lock()
            defer { condition.unlock() }
            if ticket.state == .waiting, !line.contains(where: { $0 === ticket }) { line.append(ticket) }
            while ticket.state == .waiting {
                if ticket.cancelled() {
                    leave(ticket, as: .dropped)
                    return false
                }
                let ahead = line.contains { other in
                    other !== ticket && other.priority.rawValue > ticket.priority.rawValue && !other.cancelled()
                }
                if !busy, !ahead {
                    leave(ticket, as: .reading)
                    busy = true
                    return true
                }
                condition.wait()
            }
            return false
        }

        /// A read that needs no turn, as its file isn't read whole, begins: unless it has been taken out
        /// of line, or isn't wanted any more.
        func begin(_ ticket: Ticket) -> Bool {
            condition.lock()
            defer { condition.unlock() }
            guard ticket.state == .waiting else { return false }
            leave(ticket, as: ticket.cancelled() ? .dropped : .reading)
            return ticket.state == .reading
        }

        /// Takes a read out of line, unless it has begun. Whether it's out.
        func drop(_ ticket: Ticket) -> Bool {
            condition.lock()
            defer { condition.unlock() }
            if ticket.state == .waiting { leave(ticket, as: .dropped) }
            return ticket.state == .dropped
        }

        func move(_ ticket: Ticket, to priority: Priority) {
            condition.lock()
            if ticket.priority != priority {
                ticket.priority = priority
                condition.broadcast()
            }
            condition.unlock()
        }

        /// The read has ended, however it went: if it never came to the turn, it leaves the line.
        func done(_ ticket: Ticket) {
            condition.lock()
            if ticket.state != .dropped { leave(ticket, as: .over) }
            condition.unlock()
        }

        func give() {
            condition.lock()
            busy = false
            condition.broadcast()
            condition.unlock()
        }

        /// Wakes the reads in line to look again whether they're still wanted.
        func wake() {
            condition.lock()
            condition.broadcast()
            condition.unlock()
        }

        /// (With the lock held.) The others in line look again at whose turn it is.
        private func leave(_ ticket: Ticket, as state: Ticket.State) {
            ticket.state = state
            line.removeAll { $0 === ticket }
            condition.broadcast()
        }
    }

    /// Thumbnails whose work was cancelled while they waited their turn leave the line now.
    static func wakeWaiting() { heavyReads.wake() }

    private final class Entry {
        let photo: Photo
        init(_ photo: Photo) { self.photo = photo }
    }

    private final class Request {
        let operation: Operation
        let ticket: Ticket
        let urgent: Bool
        var callbacks: [(Result) -> Void]
        init(_ operation: Operation, _ ticket: Ticket, urgent: Bool, _ callbacks: [(Result) -> Void]) {
            self.operation = operation
            self.ticket = ticket
            self.urgent = urgent
            self.callbacks = callbacks
        }
    }

    private let cache = NSCache<NSString, Entry>()
    private let queue = OperationQueue()        // photos read ahead
    private let urgentQueue = OperationQueue()  // the photo showing, and reading it at full size
    private var requests: [NSString: Request] = [:]

    init() {
        for lane in [queue, urgentQueue] {
            lane.maxConcurrentOperationCount = 2
            lane.qualityOfService = .userInitiated
        }
        // a sixteenth of the Mac's memory, from 256 MB to 1 GB
        let share = Int(clamping: ProcessInfo.processInfo.physicalMemory / 16)
        cache.totalCostLimit = min(max(share, 256 << 20), 1 << 30)
    }

    deinit {
        for request in requests.values where Self.heavyReads.drop(request.ticket) { request.operation.cancel() }
    }

    /// Calls `done` on the main thread with the photo, or why it can't be shown. `detailed` reads it at
    /// full size; `urgent` reads it before the photos read ahead.
    func load(_ url: URL, detailed: Bool = false, urgent: Bool = false, then done: @escaping (Result) -> Void) {
        let file = PhotoList.cacheKey(url)
        let key = Self.key(file, detailed)
        // a full-size copy does for the screen too
        if let photo = cache.object(forKey: key)?.photo ?? cache.object(forKey: Self.key(file, true))?.photo {
            return done(.photo(photo))
        }
        var callbacks = [done]
        if let request = requests[key] {  // already on its way
            // Read ahead, and wanted now: if it hasn't started, it starts again among the urgent reads
            // rather than wait behind the other photos read ahead.
            if urgent, !request.urgent, !request.operation.isExecuting, Self.heavyReads.drop(request.ticket) {
                request.operation.cancel()
                callbacks = request.callbacks + callbacks
            } else {
                request.callbacks.append(done)
                if urgent { Self.heavyReads.move(request.ticket, to: .showing) }
                return
            }
        }
        let side = detailed ? nil : Self.screenSide
        let ticket = Ticket(urgent ? .showing : .ahead)
        // in line at once, ahead of thumbnails that come to their turn before this read has started
        if urgent { Self.heavyReads.reserve(ticket) }
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            defer { Self.heavyReads.done(ticket) }
            guard let operation, !operation.isCancelled else { return }
            let result = Self.decode(url, side: side, ticket: ticket)
            DispatchQueue.main.async { self?.finish(key, result, by: operation) }
        }
        requests[key] = Request(operation, ticket, urgent: urgent, callbacks)
        (urgent ? urgentQueue : queue).addOperation(operation)
    }

    func preload(_ urls: [URL]) {
        for url in urls { load(url) { _ in } }
    }

    /// The user is at the first of `urls`, and the others are read ahead of going on from it: that one
    /// goes first. Reading the photos that aren't among them stops, if it hasn't begun, as the user has
    /// gone past them; so does reading ahead a photo that was wanted at once. A read under way can't be
    /// stopped: it's finished and kept, and coming back to its photo waits for it rather than read it
    /// again.
    func keepOnly(_ urls: [URL]) {
        let files = urls.map(PhotoList.cacheKey)
        let showing = Set(files.prefix(1).flatMap { [Self.key($0, false), Self.key($0, true)] })
        let near = Set(files.flatMap { [Self.key($0, false), Self.key($0, true)] })
        for (key, request) in requests {
            if showing.contains(key) {
                Self.heavyReads.move(request.ticket, to: .showing)
            } else if near.contains(key), !request.urgent {
                Self.heavyReads.move(request.ticket, to: .ahead)
            } else if Self.heavyReads.drop(request.ticket) {
                // a photo near this one is read ahead again once this one is read
                request.operation.cancel()
                requests.removeValue(forKey: key)
            }
        }
    }

    private func finish(_ key: NSString, _ result: Result, by operation: Operation) {
        // A photo taking over a quarter of the room isn't kept: NSCache would empty itself to fit it.
        if case .photo(let photo) = result, photo.cost <= cache.totalCostLimit / 4 {
            cache.setObject(Entry(photo), forKey: key, cost: photo.cost)
        }
        // not a read given up on, whose photo has been asked for again since
        guard let request = requests[key], request.operation === operation else { return }
        requests.removeValue(forKey: key)
        for callback in request.callbacks { callback(result) }
    }

    private static func key(_ file: NSString, _ detailed: Bool) -> NSString {
        "\(file)|\(detailed ? "full" : "screen")" as NSString
    }

    /// The longest side of the biggest screen, in pixels: as much as a photo that fits the window needs.
    private static var screenSide: Int {
        let sides = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }
        return Int((sides.max() ?? 2880).rounded(.up))
    }

    /// Reads the photo, turned the way the camera was held (cameras record that separately), with its
    /// longest side at most `side` pixels, or at full size for nil. Unreadable if its `ticket` is taken out
    /// of line before its turn comes, for a file read whole.
    static func decode(_ url: URL, side: Int?, ticket: Ticket = Ticket(.showing)) -> Result {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = Info(source) else { return .unreadable }
        guard info.pixels <= info.limit else { return .tooBig(info.size) }
        if info.type?.conforms(to: .gif) == true, CGImageSourceGetCount(source) > 1, info.pixels <= animationLimit,
           let image = NSImage(contentsOf: url) {
            return .photo(Photo(image: image, animated: true, pixels: info.size, detailed: true,
                                cost: Int(info.pixels) * 4))
        }
        let longest = Int(max(info.size.width, info.size.height))
        // at full size, or as big as the memory allows
        let most = info.pixels <= info.budget ? longest : Int(Double(longest) * (info.budget / info.pixels).squareRoot())
        let limit = min(most, side ?? most)
        // for the screen, a camera RAW file's own preview does if it's nearly that big
        let enough = side == nil ? nil : limit * 95 / 100
        guard let (image, preview) = read(source, info, side: limit, preview: enough, ticket: ticket)
        else { return .unreadable }
        let detailed = preview ? max(image.width, image.height) >= most : limit >= most
        return .photo(Photo(image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                            animated: false, pixels: size(info.size, matching: image), detailed: detailed,
                            cost: image.bytesPerRow * image.height))
    }

    /// A small copy for the thumbnail strip, with the pixels to fill a `cell` at `scale` pixels a point (it
    /// is cropped to fill), and the photo's whole size. Nil if it can't be read, is too big to, or
    /// `cancelled` says it's no longer wanted by the time it would be read.
    static func thumbnail(_ url: URL, filling cell: NSSize, scale: CGFloat,
                          cancelled: @escaping () -> Bool = { false }) -> (image: NSImage, pixels: NSSize)? {
        if PhotoList.isVideo(url) {
            return cancelled() ? nil : videoFrame(url, within: ceil(max(cell.width, cell.height) * scale * 2))
        }
        let ticket = Ticket(.thumbnail, cancelled: cancelled)
        defer { heavyReads.done(ticket) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = Info(source), info.pixels <= info.limit else { return nil }
        let whole = info.size
        let fill = max(cell.width * scale / whole.width, cell.height * scale / whole.height)
        let longest = max(whole.width, whole.height)
        let side = Int(min(longest, 1024, (longest * fill).rounded(.up)))
        // a camera RAW file's own preview, however small, rather than developing all of it
        guard let (image, _) = read(source, info, side: max(1, side), preview: 1, ticket: ticket) else { return nil }
        return (NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                size(whole, matching: image))
    }

    /// A frame of a video for its thumbnail, no bigger than `side` either way, turned the way it plays:
    /// one a second in, as the first is often black, or the first for a shorter video.
    private static func videoFrame(_ url: URL, within side: CGFloat) -> (image: NSImage, pixels: NSSize)? {
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: side, height: side)
        frames.requestedTimeToleranceBefore = .positiveInfinity  // the nearest frame that's quick to make
        frames.requestedTimeToleranceAfter = .positiveInfinity
        let made = Frame()
        for seconds in [1.0, 0.0] where made.image == nil {
            let done = DispatchSemaphore(value: 0)
            frames.generateCGImageAsynchronously(for: CMTime(seconds: seconds, preferredTimescale: 600)) { image, _, _ in
                made.image = image
                done.signal()
            }
            done.wait()
        }
        guard let image = made.image else { return nil }
        let size = NSSize(width: image.width, height: image.height)
        return (NSImage(cgImage: image, size: size), size)
    }

    private final class Frame: @unchecked Sendable {
        var image: CGImage?  // set before the semaphore is signalled, read after it's waited on
    }

    /// What the file says about the photo, and what that means for reading it.
    private struct Info {
        let type: UTType?
        let size: NSSize     // turned the way the camera was held
        let pixels: Double
        let budget: Double   // the most pixels to read at full size, as memory allows
        let raw: Bool
        let heavy: Bool      // read whole whatever size is asked for
        let limit: Double    // the most pixels to read at all

        init?(_ source: CGImageSource) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
            let turned = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
            size = turned ? NSSize(width: height, height: width) : NSSize(width: width, height: height)
            pixels = Double(width) * Double(height)
            let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
            self.type = type
            let depth = properties[kCGImagePropertyDepth] as? Int ?? 8
            let float = properties[kCGImagePropertyIsFloat] as? Bool ?? false
            // macOS reads floating point images, such as EXR and Radiance HDR, at 32 bits a color whatever
            // they say, and photos with more than 8 bits a color at 16
            budget = float ? floatLimit : depth > 8 ? detailLimit / 2 : detailLimit
            raw = type?.conforms(to: .rawImage) == true
            heavy = float || type.map { type in ImageLoader.heavyKinds.contains { type.conforms(to: $0) } } ?? false
            if type?.conforms(to: .gif) == true {
                limit = min(gifLimit, detailLimit)
            } else if type.map({ $0.conforms(to: .jpeg) || $0.conforms(to: .heif) || $0.conforms(to: .heic) }) == true {
                limit = pixelLimit  // read at the size of the screen; at full size only as far as memory allows
            } else if type?.identifier == "public.radiance" {
                limit = min(gifLimit, floatLimit)
            } else {
                // read whole, so no bigger than can be read at full size
                limit = float ? floatLimit : detailLimit
            }
        }
    }

    /// The picture, with its longest side at most `side` pixels, and whether it's a camera RAW file's own
    /// preview, used if its longest side is at least `preview` pixels. Files read whole are read one at a
    /// time. Nil if it can't be read, or its `ticket` was taken out of line before it began.
    private static func read(_ source: CGImageSource, _ info: Info, side: Int, preview: Int?,
                             ticket: Ticket) -> (CGImage, Bool)? {
        guard info.heavy else {
            guard heavyReads.begin(ticket) else { return nil }
            return makeImage(source, side: side).map { ($0, false) }
        }
        guard heavyReads.take(ticket) else { return nil }
        defer { heavyReads.give() }
        if info.raw, let preview, let image = makeImage(source, side: side, fromPreview: true),
           max(image.width, image.height) >= preview {
            return (image, true)
        }
        return makeImage(source, side: side).map { ($0, false) }
    }

    /// `fromPreview` takes a preview kept in the file, if there is one, rather than the whole picture.
    private static func makeImage(_ source: CGImageSource, side: Int, fromPreview: Bool = false) -> CGImage? {
        let options: [CFString: Any] = [
            fromPreview ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The photo's whole size: what the file says, unless the picture in it is another shape, as in some
    /// camera RAW files. Then it goes by the picture.
    private static func size(_ stated: NSSize, matching image: CGImage) -> NSSize {
        let made = NSSize(width: image.width, height: image.height)
        let scale = max(made.width, made.height) / max(stated.width, stated.height)
        if abs(stated.width * scale - made.width) <= 1, abs(stated.height * scale - made.height) <= 1 { return stated }
        return NSSize(width: (made.width / scale).rounded(), height: (made.height / scale).rounded())
    }
}
