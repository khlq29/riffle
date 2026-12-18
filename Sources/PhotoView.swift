import AppKit

/// Shows one photo, fitted to the window. A swipe, scroll or wheel turn asks for the next or previous
/// photo; a pinch or double-click zooms in, and then scrolling or dragging moves around the photo.
final class PhotoView: NSScrollView {
    var onPage: ((Int) -> Void)?  // +1 for the next photo, -1 for the one before
    private let canvas = PhotoCanvas()
    private let message = NSTextField(labelWithString: "")
    private var fitted = true
    private var swipe: CGFloat = 0
    private var swiped = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = CenteringClipView()
        documentView = canvas
        drawsBackground = true
        backgroundColor = .black
        hasHorizontalScroller = true
        hasVerticalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        maxMagnification = 8
        canvas.onDoubleClick = { [weak self] point in self?.toggleZoom(at: point) }

        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 15)
        message.isHidden = true
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        message.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        message.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        // a long folder name is shortened rather than running off the sides
        message.lineBreakMode = .byTruncatingMiddle
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        message.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    /// Floating scroll bars over a zoomed photo, whatever the scroll bar setting, so they take no room.
    override var scrollerStyle: NSScroller.Style { get { .overlay } set {} }

    func show(_ photo: ImageLoader.Photo) {
        message.isHidden = true
        canvas.show(photo)
        fit()
    }

    func show(message text: String) {
        canvas.clear()
        message.stringValue = text
        message.isHidden = false
    }

    /// How much to shrink the photo to fit the window. Photos smaller than the window keep their size.
    private var fitScale: CGFloat {
        let photo = canvas.frame.size, area = contentSize
        guard photo.width > 0, photo.height > 0, area.width > 0, area.height > 0 else { return 1 }
        return min(1, area.width / photo.width, area.height / photo.height)
    }

    var isZoomedIn: Bool { magnification > fitScale * 1.001 }

    func fit() {
        let scale = fitScale
        minMagnification = scale
        magnification = scale
        fitted = true
    }

    func zoom(by factor: CGFloat) {
        let visible = documentVisibleRect
        let target = min(maxMagnification, max(fitScale, magnification * factor))
        setMagnification(target, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        fitted = !isZoomedIn
    }

    private func toggleZoom(at point: NSPoint) {
        if isZoomedIn {
            fit()
        } else {
            setMagnification(min(maxMagnification, max(1, fitScale * 2.5)), centeredAt: point)
            fitted = false
        }
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        fitted = !isZoomedIn
    }

    /// A two-finger double tap on the trackpad.
    override func smartMagnify(with event: NSEvent) {
        toggleZoom(at: canvas.convert(event.locationInWindow, from: nil))
    }

    /// The window changed size, for example on entering full screen: fit the photo again.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if fitted { fit() }
    }

    override func scrollWheel(with event: NSEvent) {
        if isZoomedIn { return super.scrollWheel(with: event) }  // move around the zoomed photo
        guard event.momentumPhase.isEmpty else { return }       // the glide after the fingers lift
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let delta = abs(dx) > abs(dy) ? dx : dy
        guard event.hasPreciseScrollingDeltas else {
            // A mouse wheel: each notch is one photo, down or right for the next, as on Windows,
            // whichever way the scrolling direction setting turns it.
            let physical = event.isDirectionInvertedFromDevice ? -delta : delta
            if physical != 0 { onPage?(physical < 0 ? 1 : -1) }
            return
        }
        // A trackpad: one photo for each swipe. Pushing the photo left or up brings the next one.
        if event.phase == .began || event.phase == .mayBegin { swipe = 0; swiped = false }
        swipe += delta
        if !swiped, abs(swipe) > 40 {
            swiped = true
            onPage?(swipe < 0 ? 1 : -1)
        }
        if event.phase == .ended || event.phase == .cancelled { swipe = 0; swiped = false }
    }
}

/// Keeps a photo smaller than the window in its middle, instead of its bottom-left corner.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if rect.width > document.frame.width { rect.origin.x = (document.frame.width - rect.width) / 2 }
        if rect.height > document.frame.height { rect.origin.y = (document.frame.height - rect.height) / 2 }
        return rect
    }
}

/// The photo itself, drawn by the graphics card, smoothed when shrunk. GIFs play in an image view.
final class PhotoCanvas: NSView {
    var onDoubleClick: ((NSPoint) -> Void)?
    private var still: CGImage?
    private let player = PassThroughImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        player.imageScaling = .scaleAxesIndependently
        player.animates = true
        player.autoresizingMask = [.width, .height]
        player.isHidden = true
        addSubview(player)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.contents = still
        layer.contentsGravity = .resize
        layer.minificationFilter = .trilinear
        layer.magnificationFilter = .linear
    }

    func show(_ photo: ImageLoader.Photo) {
        setFrameSize(photo.pixels)
        if photo.animated {
            still = nil
            player.frame = bounds
            player.image = photo.image
            player.isHidden = false
        } else {
            player.image = nil
            player.isHidden = true
            still = photo.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        needsDisplay = true
    }

    func clear() {
        still = nil
        player.image = nil
        player.isHidden = true
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(convert(event.locationInWindow, from: nil)) }
    }

    /// Dragging moves around a zoomed photo.
    override func mouseDragged(with event: NSEvent) {
        guard let clip = superview as? NSClipView, clip.frame.width > 0 else { return }
        let scale = clip.bounds.width / clip.frame.width  // photo pixels for each point on screen
        var origin = clip.bounds.origin
        origin.x -= event.deltaX * scale
        origin.y += event.deltaY * scale
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        (clip.superview as? NSScrollView)?.reflectScrolledClipView(clip)
    }
}

/// An image view that lets clicks through to the photo under it.
final class PassThroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
