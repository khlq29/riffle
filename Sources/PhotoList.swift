import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Which files are photos, and in what order to show them.
enum PhotoList {
    /// The kinds of image macOS can open: JPEG, PNG, HEIC, GIF, TIFF, WebP, camera RAW and more.
    static let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    static func isPhoto(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey]),
              values.isRegularFile == true, let type = values.contentType else { return false }
        return readable.contains(type.identifier)
    }

    /// Every photo in a folder, in the order Finder lists them by name (2 before 10).
    static func photos(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentTypeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []
        return sorted(items.filter(isPhoto))
    }

    static func sorted(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

/// Decodes photos off the main thread and keeps the last few, so going back and forth is instant.
final class ImageLoader {
    struct Photo {
        let image: NSImage
        let animated: Bool  // a GIF with several frames, which plays
        let pixels: NSSize
    }

    private final class Entry {
        let photo: Photo
        init(_ photo: Photo) { self.photo = photo }
    }

    private let cache = NSCache<NSURL, Entry>()
    private let queue = DispatchQueue(label: "photos", qos: .userInitiated, attributes: .concurrent)
    private var waiting: [URL: [(Photo?) -> Void]] = [:]

    init() { cache.totalCostLimit = 1_000_000_000 }  // about 1 GB of decoded photos

    func cached(_ url: URL) -> Photo? { cache.object(forKey: url as NSURL)?.photo }

    /// Calls `done` on the main thread with the photo, or nil if it can't be read.
    func load(_ url: URL, then done: @escaping (Photo?) -> Void) {
        if let photo = cached(url) { return done(photo) }
        if waiting[url] != nil { waiting[url]?.append(done); return }  // already on its way
        waiting[url] = [done]
        queue.async {
            let photo = Self.decode(url)
            DispatchQueue.main.async {
                if let photo {
                    let cost = Int(photo.pixels.width * photo.pixels.height) * 4
                    self.cache.setObject(Entry(photo), forKey: url as NSURL, cost: cost)
                }
                for callback in self.waiting.removeValue(forKey: url) ?? [] { callback(photo) }
            }
        }
    }

    func preload(_ urls: [URL]) {
        for url in urls { load(url) { _ in } }
    }

    /// The whole photo, turned the way the camera was held: cameras record that separately.
    static func decode(_ url: URL) -> Photo? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        if type?.conforms(to: .gif) == true, CGImageSourceGetCount(source) > 1, let image = NSImage(contentsOf: url) {
            return Photo(image: image, animated: true, pixels: image.size)
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let size = NSSize(width: image.width, height: image.height)
        return Photo(image: NSImage(cgImage: image, size: size), animated: false, pixels: size)
    }

    /// A small copy for the thumbnail strip, at most `pixels` wide or high.
    static func thumbnail(_ url: URL, pixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
