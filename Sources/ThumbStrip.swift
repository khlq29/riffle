import AppKit

/// The thumbnail strip: a floating glass bar along the bottom with the photo's name and a row of every
/// photo. The one showing is ringed, and the row slides to put it in the middle whenever it changes.
/// Click a thumbnail to show that photo; drag the row, or scroll over it, to look along it. It stays
/// where you leave it until you go to another photo, change the order, or make the window wider or
/// narrower.
final class ThumbStrip: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let thumbSize = NSSize(width: 78, height: 58)
    static let spacing: CGFloat = 6
    static let margin: CGFloat = 12  // the least room at either end of the row
    var onPick: ((Int) -> Void)?
    var onButton: (() -> Void)?
    /// The row was pressed or dragged: that's using the controls, as moving the mouse is.
    var onActivity: (() -> Void)?
    /// The menu for a thumbnail that's right-clicked or Control-clicked.
    var menuForPhoto: ((Int) -> NSMenu?)? {
        get { collection.menuForPhoto }
        set { collection.menuForPhoto = newValue }
    }
    private(set) var photos: [URL] = []
    /// Whether to make thumbnails: not while the strip is turned off.
    var makesThumbnails = true {
        didSet {
            guard makesThumbnails != oldValue else { return }
            if makesThumbnails {
                refill()
            } else {
                work.cancelAllOperations()  // those being read finish; the rest are made if it's turned on again
                ImageLoader.wakeWaiting()
            }
        }
    }

    private let layout = NSCollectionViewFlowLayout()
    private let collection = StripCollectionView()
    private let row = StripScrollView()
    private let caption = NSTextField(labelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private final class Thumb {
        let image: NSImage
        let pixels: NSSize  // the whole photo's size
        init(_ image: NSImage, _ pixels: NSSize) {
            self.image = image
            self.pixels = pixels
        }
    }
    private let thumbs = NSCache<NSString, Thumb>()  // keyed by thumbKey: kept when a photo is renamed
    private var unreadable = Set<NSString>()  // no thumbnail could be made: don't try again until asked to
    private let work = OperationQueue()
    private var current = 0
    private var newPhotos = true  // the row hasn't moved since the photos changed: jump, don't slide
    private var centredOn: URL?  // the photo the row last moved to
    private var centredFile: PhotoList.Version?  // and which file that is, to know it again if it's renamed

    override init(frame: NSRect) {
        super.init(frame: frame)
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .utility  // after the photo itself

        layout.scrollDirection = .horizontal
        layout.itemSize = Self.thumbSize
        layout.minimumLineSpacing = Self.spacing
        layout.sectionInset = NSEdgeInsets(top: 0, left: Self.margin, bottom: 0, right: Self.margin)
        collection.collectionViewLayout = layout
        // as high as the row from the start: a row of no height has no room to lay thumbnails out in
        collection.frame = NSRect(x: 0, y: 0, width: 600, height: Self.thumbSize.height + 4)
        collection.isSelectable = true
        collection.backgroundColors = [.clear]
        collection.dataSource = self
        collection.delegate = self
        collection.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.id)
        collection.onClick = { [weak self] index in self?.clicked(index) }
        collection.onMoved = { [weak self] in self?.row.movedByUser = true }
        collection.onActivity = { [weak self] in self?.onActivity?() }

        row.documentView = collection
        row.drawsBackground = false
        row.contentView.drawsBackground = false
        row.verticalScrollElasticity = .none
        row.onResize = { [weak self] in
            self?.fitThumbnails()
            self?.centre(animated: false)
        }
        row.onScroll = { [weak self] in self?.refill() }

        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        // Room for the whole caption when the window has it (above the strip's 490), but a long name
        // never widens the window (below 500): it's shortened in the middle instead.
        caption.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(495), for: .horizontal)

        // A button after the caption, shown only when there's something to do, such as letting Riffle
        // see the rest of a folder.
        button.bezelStyle = .inline
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.target = self
        button.action = #selector(buttonClicked)
        button.isHidden = true
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let top = NSStackView(views: [caption, button])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = 8

        let content = NSView()
        for view in [top, row] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 9),
            top.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            top.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 7),
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -2),
            row.heightAnchor.constraint(equalToConstant: Self.thumbSize.height + 4),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -9),
        ])

        let panel = glassPanel(around: content, cornerRadius: 24)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// As wide as the thumbnails need, so a few photos make a short bar.
    var preferredWidth: CGFloat { thumbnailsWidth + 2 * Self.margin + 4 }

    /// The thumbnails side by side, without the room at the ends.
    private var thumbnailsWidth: CGFloat {
        photos.isEmpty ? 0 : CGFloat(photos.count) * (Self.thumbSize.width + Self.spacing) - Self.spacing
    }

    /// Puts in another list of photos. `keepingPlace`: it's the same photos with some added or taken
    /// away, so a row that was moved along keeps the same thumbnails in sight. Otherwise the row goes to
    /// the photo showing.
    func setPhotos(_ list: [URL], keepingPlace: Bool) {
        holdThumbnails()
        let anchor = keepingPlace && row.movedByUser ? middleThumbnail() : nil
        photos = list
        unreadable.removeAll()  // what stopped them may have been put right
        collection.reloadData()
        window?.layoutIfNeeded()
        fitThumbnails()
        if let anchor {
            keep(anchor)
        } else {
            newPhotos = true  // to the photo showing at once: it stays still while the others move
            row.movedByUser = false
        }
    }

    /// Thumbnails wait for the rest of this turn of the run loop, so that a photo asked for along with a
    /// new list of photos is read before them.
    private func holdThumbnails() {
        guard !work.isSuspended else { return }
        work.isSuspended = true
        DispatchQueue.main.async { [weak self] in self?.work.isSuspended = false }
    }

    /// Looks again at the thumbnails in sight: ones that couldn't be made are tried again, as the reason
    /// may have gone, and ones whose photo has changed are made again.
    func refresh() {
        unreadable.removeAll()
        for case let item as ThumbItem in collection.visibleItems() {
            guard let url = item.url, let key = item.key, key != Self.thumbKey(url) else { continue }
            item.work?.cancel()
            item.work = nil
            makeThumbnail(for: item)  // the old one shows until the new one's made
        }
        refill()
    }

    /// Makes `index` the current photo: rings its thumbnail and moves the row to put it in the middle,
    /// sliding there from the last one, or jumping there for a new set of photos. A row moved along
    /// stays where it is while the photo showing is the same.
    func show(_ index: Int, caption text: String) {
        caption.stringValue = text
        guard photos.indices.contains(index) else { return }
        current = index
        collection.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        window?.layoutIfNeeded()  // new photos can make the row a new width: measure it after
        fitThumbnails()
        if !newPhotos, row.movedByUser, isCentred(photos[index]) { return }
        let slide = !newPhotos && canSlide
        newPhotos = false
        centre(animated: slide)
    }

    /// Whether `url` is the photo the row last went to: the same name, or the same file renamed since, as
    /// when it or its folder is renamed.
    private func isCentred(_ url: URL) -> Bool {
        guard let centredOn else { return false }
        if url == centredOn { return true }
        guard let file = centredFile, !photos.contains(centredOn) else { return false }
        return PhotoList.version(url)?.sameFile(as: file) == true
    }

    /// The thumbnails around the one in the middle of the row, nearest first, each with how many places
    /// it is from that one; and where that one starts, from the row's left edge.
    private func middleThumbnail() -> (near: [(url: URL, step: Int)], offset: CGFloat)? {
        guard !photos.isEmpty else { return nil }
        let pitch = Self.thumbSize.width + Self.spacing
        let x = row.contentView.bounds.origin.x
        let middle = Int(((x + row.contentView.bounds.width / 2 - layout.sectionInset.left) / pitch).rounded(.down))
        let index = min(max(0, middle), photos.count - 1)
        var near = [(url: photos[index], step: 0)]
        var step = 1
        while near.count < 64, index - step >= 0 || index + step < photos.count {
            for position in [index + step, index - step] where photos.indices.contains(position) {
                near.append((photos[position], position - index))
            }
            step += 1
        }
        return (near, layout.sectionInset.left + CGFloat(index) * pitch - x)
    }

    /// Moves the row so the thumbnail that was in its middle is where it was; if it's gone, the nearest
    /// one still there keeps its place.
    private func keep(_ anchor: (near: [(url: URL, step: Int)], offset: CGFloat)) {
        let positions = Dictionary(photos.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        guard let (position, step) = anchor.near.lazy.compactMap({ near in positions[near.url].map { ($0, near.step) } }).first
        else { return }  // none of them is there any more: the row stays as it is
        let pitch = Self.thumbSize.width + Self.spacing
        let x = layout.sectionInset.left + CGFloat(position - step) * pitch - anchor.offset
        let target = min(max(0, x), row.furthest)
        if abs(target - row.contentView.bounds.origin.x) > 0.5 { row.scroll(toX: target, animated: false) }
    }

    /// Whether moving the row should be seen: not while it's out of sight, or if motion is reduced.
    private var canSlide: Bool {
        window?.isVisible == true && !isHiddenOrHasHiddenAncestor && alphaValue > 0
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// A click on a thumbnail shows that photo. On the one showing, it brings the row back to it, without
    /// reading the photo again and losing its zoom.
    private func clicked(_ index: Int) {
        if index == current { centre(animated: canSlide) } else { onPick?(index) }
    }

    func setCaption(_ text: String) { caption.stringValue = text }

    /// A photo's thumbnail and the photo's whole size, if the strip has made it: a stand-in to show while
    /// the photo itself is read.
    func preview(for url: URL) -> (image: NSImage, pixels: NSSize)? {
        thumbs.object(forKey: Self.thumbKey(url)).map { ($0.image, $0.pixels) }
    }

    /// Which file, and which version of it: a thumbnail stays good when its photo is renamed.
    private static func thumbKey(_ url: URL) -> NSString {
        (PhotoList.version(url)?.key ?? url.path) as NSString
    }

    /// Shows a button with `title` after the caption, or hides it for nil.
    func setButton(_ title: String?) {
        button.title = title ?? ""
        button.isHidden = title == nil
    }

    @objc private func buttonClicked() { onButton?() }

    /// Puts the thumbnails in the middle of the row when there are too few to fill it, and tells the row
    /// how far it can scroll.
    private func fitThumbnails() {
        let spare = max(0, row.contentView.bounds.width - thumbnailsWidth - 2 * Self.margin)
        let end = Self.margin + (spare / 2).rounded(.down)
        if layout.sectionInset.left != end {
            layout.sectionInset = NSEdgeInsets(top: 0, left: end, bottom: 0, right: end)
            layout.invalidateLayout()
        }
        row.contentWidth = thumbnailsWidth + 2 * end
    }

    /// Scrolls the row to put the current photo's thumbnail in its middle, or as near as its ends allow.
    private func centre(animated: Bool) {
        guard photos.indices.contains(current) else { return }
        let middle = layout.sectionInset.left + CGFloat(current) * (Self.thumbSize.width + Self.spacing)
            + Self.thumbSize.width / 2
        let width = row.contentView.bounds.width
        let target = min(max(0, middle - width / 2), row.furthest)
        let from = row.contentView.bounds.origin.x
        if animated, abs(target - from) > width {
            // A long way, as to the last photo: jump to a row's width short of it and slide the rest, rather
            // than slide past, and make, every thumbnail in between.
            row.scroll(toX: target > from ? target - width : target + width, animated: false)
        }
        row.scroll(toX: target, animated: animated)
        row.ignoreGlide()
        centredOn = photos[current]
        centredFile = PhotoList.version(photos[current])
        row.movedByUser = false
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        photos.count
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: ThumbItem.id, for: indexPath) as! ThumbItem
        let url = photos[indexPath.item]
        item.work?.cancel()  // made for another photo, before this item was reused
        item.work = nil
        item.url = url
        item.key = nil
        item.thumb.isVideo = PhotoList.isVideo(url)
        item.thumb.setAccessibilityLabel(item.thumb.isVideo ? "\(url.lastPathComponent), video" : url.lastPathComponent)
        item.thumb.onPress = { [weak self, weak item] in  // VoiceOver's press
            guard let self, let item, let path = self.collection.indexPath(for: item) else { return }
            self.clicked(path.item)
        }
        item.thumb.image = nil
        makeThumbnail(for: item)
        return item
    }

    /// Shows the item's thumbnail if it's made, or starts making it.
    private func makeThumbnail(for item: ThumbItem) {
        guard let url = item.url else { return }
        let key = Self.thumbKey(url)
        if let thumb = thumbs.object(forKey: key) {
            item.thumb.image = thumb.image
            item.key = key
            return
        }
        guard makesThumbnails, !unreadable.contains(key) else { return }
        // sharp on the sharpest screen there is, and at least on a Retina one
        let scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard operation?.isCancelled == false else { return }
            let made = ImageLoader.thumbnail(url, filling: Self.thumbSize, scale: scale,
                                             cancelled: { operation?.isCancelled != false })
            // passed over while it waited its turn: it's made when it comes back into sight
            let skipped = made == nil && operation?.isCancelled != false
            OperationQueue.main.addOperation {
                if skipped { return }
                if let made {
                    self?.thumbs.setObject(Thumb(made.image, made.pixels), forKey: key)
                } else {
                    self?.unreadable.insert(key)
                }
                if item.url == url {  // not reused for another photo meanwhile
                    item.thumb.image = made?.image
                    item.key = key
                }
            }
        }
        item.work = operation
        work.addOperation(operation)
    }

    /// The row moved. Thumbnails that went out of sight before they were made wait, so the ones that came
    /// into sight come first; those come now if they were passed over.
    private func refill() {
        guard makesThumbnails else { return }
        let sight = collection.visibleRect.insetBy(dx: -Self.thumbSize.width, dy: 0)  // and one either side
        for case let item as ThumbItem in collection.visibleItems() {
            if sight.intersects(item.view.frame) {
                if item.thumb.image == nil, item.work.map({ $0.isCancelled || $0.isFinished }) ?? true {
                    makeThumbnail(for: item)
                }
            } else if let work = item.work, !work.isExecuting, !work.isFinished {
                work.cancel()
                item.work = nil
            }
        }
    }

    /// A thumbnail scrolled out of sight: don't make it now, so the ones in sight come sooner.
    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        guard let work = (item as? ThumbItem)?.work, !work.isFinished else { return }
        work.cancel()
        ImageLoader.wakeWaiting()  // if it was waiting its turn at a file read whole
    }

    /// Back in sight, as when thumbnails are turned on again: what's in sight is made now. While hidden,
    /// nothing is in sight.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        refill()
    }

    // Clicks are handled by the row itself (StripCollectionView); this is for choosing with the keyboard
    // or VoiceOver.
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let index = indexPaths.first?.item, index != current { onPick?(index) }
    }
}

final class ThumbItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("thumb")
    var url: URL?
    var key: NSString?    // which version of the photo its thumbnail is of
    var work: Operation?  // making its thumbnail
    let thumb = ThumbView()

    override func loadView() { view = thumb }

    override var isSelected: Bool {
        didSet { thumb.selected = isSelected }
    }

    // VoiceOver can land on the item's own group as well as on its thumbnail: both can be pressed, and
    // both say whether it's the photo showing.
    @objc func accessibilityPerformPress() -> Bool { thumb.accessibilityPerformPress() }
    @objc func isAccessibilitySelected() -> Bool { isSelected }
}

/// One thumbnail, cropped to fill its rounded square, with a white ring when it is the photo showing, and
/// a play mark in its corner when it's a video.
final class ThumbView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var isVideo = false { didSet { needsDisplay = true } }
    private let playMark: CALayer = {
        let circle = CAShapeLayer()
        circle.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 18, height: 18), transform: nil)
        circle.fillColor = NSColor(white: 0, alpha: 0.55).cgColor
        let triangle = CAShapeLayer()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 7, y: 5))
        path.addLine(to: CGPoint(x: 7, y: 13))
        path.addLine(to: CGPoint(x: 13.5, y: 9))
        path.closeSubpath()
        triangle.path = path
        triangle.fillColor = NSColor.white.cgColor
        circle.addSublayer(triangle)
        circle.frame = CGRect(x: 5, y: 5, width: 18, height: 18)
        return circle
    }()
    var selected = false {
        didSet {
            needsDisplay = true
            setAccessibilitySelected(selected)
        }
    }
    var onPress: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.addSublayer(playMark)
        setAccessibilityElement(true)  // read out by its photo's name
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }

    override var wantsUpdateLayer: Bool { true }

    // A click on a thumbnail shows that photo even when Riffle is in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.contents = image
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        layer.borderWidth = selected ? 2.5 : 0
        layer.borderColor = NSColor.white.cgColor
        layer.opacity = selected ? 1 : 0.72
        if playMark.superlayer !== layer { layer.addSublayer(playMark) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playMark.isHidden = !isVideo
        CATransaction.commit()
    }
}

/// The strip's thumbnails. A click shows that photo; a drag slides the row along, and a quick drag
/// keeps it gliding for a moment after you let go.
final class StripCollectionView: NSCollectionView {
    var onClick: ((Int) -> Void)?
    var onActivity: (() -> Void)?
    /// The row was dragged along, or stopped where it was going.
    var onMoved: (() -> Void)?
    var menuForPhoto: ((Int) -> NSMenu?)?
    private var lastPressPicked = false  // the last press showed a photo

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        return menuForPhoto?(path.item)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {  // a Control-click is a right-click
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        guard let window, let row = enclosingScrollView as? StripScrollView else { return }
        onActivity?()
        defer { onActivity?() }  // and the controls stay a while after letting go
        let start = event.locationInWindow
        // A press stops a row that is gliding or sliding, and does no more. The second press of a
        // double-click doesn't stop it: the first click's slide is taking the row to the photo it picked.
        // After a press that picked nothing, as one that stopped the row, the next one counts on its own.
        let single = event.clickCount == 1 || !lastPressPicked
        if single { lastPressPicked = false }
        let caught = single && row.isSliding
        if caught { onMoved?() }
        if single { row.scroll(toX: row.contentView.bounds.origin.x, animated: false) }
        var startX = row.contentView.bounds.origin.x
        var dragging = false
        var trail = [(time: event.timestamp, x: start.x)]
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = next.locationInWindow
            trail.append((next.timestamp, point.x))
            if !dragging, hypot(point.x - start.x, point.y - start.y) > 3 {
                dragging = true
                onMoved?()
                NSCursor.closedHand.push()
                // From where the row is now, as the second press of a double-click leaves the first
                // click's slide going. What was under the pointer stays under it.
                startX = row.contentView.bounds.origin.x
            }
            if dragging { row.scroll(toX: startX - (point.x - start.x), animated: false) }
            guard next.type == .leftMouseUp else { continue }

            if dragging {
                NSCursor.pop()
                // How fast it was moving as you let go, over the last few hundredths of a second: held
                // still before letting go, it stays put.
                let recent = trail.filter { next.timestamp - $0.time <= 0.08 }
                if let first = recent.first, let last = recent.last, last.time - first.time > 0.01 {
                    let speed = (last.x - first.x) / CGFloat(last.time - first.time)  // points a second
                    if abs(speed) > 250 {
                        row.scroll(toX: row.contentView.bounds.origin.x - speed * 0.3, animated: true,
                                   duration: 0.6, timing: .easeOut)
                    }
                }
            } else if single, !caught, let path = indexPathForItem(at: convert(start, from: nil)) {
                lastPressPicked = true
                onClick?(path.item)
            }
            return
        }
    }
}

/// The strip's row. It never shows a scroll bar, whatever the scroll bar setting: a classic scroll bar
/// would take room from the thumbnails. Scrolling up or down over it moves it along too, and each end
/// fades out while there are more thumbnails past it.
final class StripScrollView: NSScrollView {
    override var hasHorizontalScroller: Bool { get { false } set {} }
    override var hasVerticalScroller: Bool { get { false } set {} }
    override var scrollerStyle: NSScroller.Style { get { .overlay } set {} }

    /// The thumbnails' width, with the room at the ends: how far the row can scroll.
    var contentWidth: CGFloat = 0 { didSet { updateFade() } }
    /// Called when the row changes width, for the strip to put the current thumbnail back in the middle.
    var onResize: (() -> Void)?
    /// Called as the row moves along.
    var onScroll: (() -> Void)?
    /// Whether the row is sliding or gliding on its own.
    private(set) var isSliding = false
    /// Whether the user has moved the row along since it last went to the photo showing.
    var movedByUser = false
    private var slides = 0
    private var lastWidth: CGFloat = -1
    private let fade = CAGradientLayer()
    private var axis: NSEvent.GestureAxis?  // the way a trackpad swipe started
    private var swiping = false  // in a trackpad swipe, between its start and its end
    private var glideIgnored = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        NotificationCenter.default.addObserver(self, selector: #selector(clipMoved),
                                               name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The furthest the row can scroll.
    var furthest: CGFloat { max(0, contentWidth - contentView.bounds.width) }

    /// Scrolls so `x` is at the row's left edge, as near as its ends allow: sliding there, or at once.
    func scroll(toX x: CGFloat, animated: Bool, duration: TimeInterval = 0.3,
                timing: CAMediaTimingFunctionName = .easeInEaseOut) {
        let clip = contentView
        let target = NSPoint(x: min(max(0, x), furthest), y: clip.bounds.origin.y)
        slides += 1
        let slide = slides
        isSliding = animated && target != clip.bounds.origin
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = animated ? duration : 0  // no time at all also stops a slide under way
            context.timingFunction = CAMediaTimingFunction(name: timing)
            clip.animator().setBoundsOrigin(target)
        }, completionHandler: { [weak self] in
            if self?.slides == slide { self?.isSliding = false }
        })
    }

    /// The row was put somewhere on purpose: the glide left over from an earlier swipe over it mustn't
    /// carry it off again. The next swipe moves it as usual.
    func ignoreGlide() { glideIgnored = true }

    override func scrollWheel(with event: NSEvent) {
        // A new swipe: one starting here, or one that started somewhere else and has come over the row.
        let phase = event.phase
        if phase.contains(.began) || phase.contains(.mayBegin) || (!phase.isEmpty && !swiping) {
            axis = nil
            glideIgnored = false
        }
        if !phase.isEmpty { swiping = !phase.contains(.ended) && !phase.contains(.cancelled) }
        if !event.momentumPhase.isEmpty, glideIgnored { return }
        // The row only goes sideways, so scrolling up or down moves it along as well. A trackpad swipe keeps
        // to the way it started, so a slanting one doesn't shake the row back and forth.
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let along: CGFloat
        if event.phase.isEmpty, event.momentumPhase.isEmpty {
            along = abs(dx) >= abs(dy) ? dx : dy  // a mouse wheel
        } else {
            if axis == nil, dx != 0 || dy != 0 { axis = abs(dx) >= abs(dy) ? .horizontal : .vertical }
            along = axis == .vertical ? dy : dx
        }
        guard along != 0 else { return }
        let step = event.hasPreciseScrollingDeltas ? along : along * 24  // a mouse wheel turns in notches
        movedByUser = true
        scroll(toX: contentView.bounds.origin.x - step, animated: false)
    }

    override func tile() {
        super.tile()
        updateFade()
        let width = contentView.bounds.width
        guard width != lastWidth else { return }
        lastWidth = width
        onResize?()
    }

    @objc private func clipMoved() {
        updateFade()
        onScroll?()
    }

    /// Fades out each end of the row that has more thumbnails past it.
    private func updateFade() {
        guard let layer, bounds.width > 0 else { return }
        if layer.mask !== fade { layer.mask = fade }
        // An end fades only while a thumbnail is cut off there, not when just the margin is.
        let x = contentView.bounds.origin.x
        let edge = min(24, bounds.width / 4) / bounds.width
        let left = x > ThumbStrip.margin + 0.5 ? edge : 0
        let right = x < furthest - ThumbStrip.margin - 0.5 ? edge : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = layer.bounds
        fade.locations = [0, NSNumber(value: Double(left)), NSNumber(value: Double(1 - right)), 1]
        CATransaction.commit()
    }
}
