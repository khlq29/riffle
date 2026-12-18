import AppKit

/// The thumbnail strip: a floating glass bar along the bottom with the photo's name and a row of every
/// photo, the one showing ringed. Clicking a thumbnail shows that photo.
final class ThumbStrip: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let thumbSize = NSSize(width: 78, height: 58)
    static let spacing: CGFloat = 6
    var onPick: ((Int) -> Void)?
    var photos: [URL] = [] { didSet { collection.reloadData() } }

    private let collection = NSCollectionView()
    private let caption = NSTextField(labelWithString: "")
    private let thumbs = NSCache<NSURL, NSImage>()
    private let work = OperationQueue()

    override init(frame: NSRect) {
        super.init(frame: frame)
        work.maxConcurrentOperationCount = 4
        work.qualityOfService = .userInitiated

        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = Self.thumbSize
        layout.minimumLineSpacing = Self.spacing
        layout.sectionInset = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        collection.collectionViewLayout = layout
        // as high as the row from the start: a row of no height has no room to lay thumbnails out in
        collection.frame = NSRect(x: 0, y: 0, width: 600, height: Self.thumbSize.height + 4)
        collection.isSelectable = true
        collection.backgroundColors = [.clear]
        collection.dataSource = self
        collection.delegate = self
        collection.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.id)

        let row = StripScrollView()
        row.documentView = collection
        row.drawsBackground = false
        row.contentView.drawsBackground = false
        row.verticalScrollElasticity = .none

        caption.font = .systemFont(ofSize: 12, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        // Room for the whole caption when the window has it (above the strip's 490), but a long name
        // never widens the window (below 500): it's shortened in the middle instead.
        caption.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(495), for: .horizontal)

        let content = NSView()
        for view in [caption, row] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            caption.topAnchor.constraint(equalTo: content.topAnchor, constant: 9),
            caption.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            caption.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 7),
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
    var preferredWidth: CGFloat {
        CGFloat(photos.count) * (Self.thumbSize.width + Self.spacing) - Self.spacing + 28
    }

    func show(_ index: Int, caption text: String) {
        caption.stringValue = text
        guard photos.indices.contains(index) else { return }
        let path = IndexPath(item: index, section: 0)
        collection.selectionIndexPaths = [path]
        collection.layoutSubtreeIfNeeded()
        collection.animator().scrollToItems(at: [path], scrollPosition: .centeredHorizontally)
    }

    func setCaption(_ text: String) { caption.stringValue = text }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        photos.count
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: ThumbItem.id, for: indexPath) as! ThumbItem
        let url = photos[indexPath.item]
        item.url = url
        item.thumb.image = thumbs.object(forKey: url as NSURL)
        if item.thumb.image == nil {
            let pixels = Int(Self.thumbSize.width * 2.5)
            work.addOperation { [weak self] in
                guard let image = ImageLoader.thumbnail(url, pixels: pixels) else { return }
                OperationQueue.main.addOperation {
                    self?.thumbs.setObject(image, forKey: url as NSURL)
                    if item.url == url { item.thumb.image = image }  // not reused for another photo meanwhile
                }
            }
        }
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        if let index = indexPaths.first?.item { onPick?(index) }
    }
}

final class ThumbItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("thumb")
    var url: URL?
    let thumb = ThumbView()

    override func loadView() { view = thumb }

    override var isSelected: Bool {
        didSet { thumb.selected = isSelected }
    }
}

/// One thumbnail, cropped to fill its rounded square, with a white ring when it is the photo showing.
final class ThumbView: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var selected = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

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
    }
}

/// The strip's row. It never shows a scroll bar, whatever the scroll bar setting: a classic scroll bar
/// would take room from the thumbnails. A mouse wheel turns it sideways.
final class StripScrollView: NSScrollView {
    override var hasHorizontalScroller: Bool { get { false } set {} }
    override var hasVerticalScroller: Bool { get { false } set {} }
    override var scrollerStyle: NSScroller.Style { get { .overlay } set {} }

    override func scrollWheel(with event: NSEvent) {
        guard !event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else {
            return super.scrollWheel(with: event)
        }
        var origin = contentView.bounds.origin
        origin.x -= event.scrollingDeltaY * 24
        contentView.scroll(to: contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin)
        reflectScrolledClipView(contentView)
    }
}
