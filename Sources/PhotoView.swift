import AppKit

/// Shows one photo, fitted to the window. A swipe, scroll or wheel turn asks for the next or previous
/// photo; a pinch or double-click zooms in, and then scrolling or dragging moves around the photo.
/// Double-click and drag work anywhere in the window, not only on the photo, except on the title bar of
/// a window that isn't full screen, which keeps them. Dragging a photo that isn't zoomed in, or a video,
/// moves the window.
final class PhotoView: NSScrollView {
    var onPage: ((Int) -> Void)?  // +1 for the next photo, -1 for the one before
    var contextMenu: (() -> NSMenu?)?  // for a right-click or Control-click
    /// The photo is zoomed in past the pixels read from it: read it at full size, and call showDetail.
    var onNeedsDetail: (() -> Void)?
    /// A click that isn't a drag or a double-click: it plays or pauses a video showing.
    var onClick: (() -> Void)?
    private var pressedAt: NSPoint?
    private var press: NSEvent?  // the mouse going down, kept for moving the window if it's a drag
    private let canvas = PhotoCanvas()
    private let message = NSTextField(labelWithString: "")
    private var fitted = true
    private var detailed = true  // the photo showing was read at full size
    private var swipe: CGFloat = 0
    private var swiped = false
    private var lastSmoothScroll: TimeInterval = 0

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
        canvas.onPress = { [weak self] event in self?.keep(event) }
        canvas.onDrag = { [weak self] event in self?.dragged(event) }
        canvas.onDragEnd = { [weak self] in self?.endPan() }
        canvas.onMenu = { [weak self] in self?.contextMenu?() }

        // Placed by tile(), as a scroll view doesn't lay out its other subviews with constraints.
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 15)
        message.alignment = .center
        message.lineBreakMode = .byTruncatingMiddle  // a long folder name is shortened in the middle
        addSubview(message)
        hideMessage()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    /// The photo shows under the window's title bar, which is still the title bar, as in any app: dragging
    /// there moves the window (on macOS 15 and later, dragging it to the left or right edge of the screen or
    /// into a corner snaps it there), and a double-click there does what System Settings says (ContentView
    /// sees to that). So outside full screen, where the window fills the screen, the photo leaves presses
    /// of the left button there to the title bar. Everything else there is still the photo's, as it is
    /// below: a swipe, a scroll, a pinch, a right-click or a Control-click.
    override var mouseDownCanMoveWindow: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let window, !window.styleMask.contains(.fullScreen), let superview,
           let event = NSApp.currentEvent, event.type == .leftMouseDown, !event.modifierFlags.contains(.control),
           superview.convert(point, to: nil).y >= window.contentLayoutRect.maxY { return nil }
        return super.hitTest(point)
    }

    /// Floating scroll bars over a zoomed photo, whatever the scroll bar setting, so they take no room.
    override var scrollerStyle: NSScroller.Style { get { .overlay } set {} }

    /// Whether a photo is showing, rather than a message or a stand-in while one is read.
    var hasPhoto: Bool { canvas.hasPhoto }

    func show(_ photo: ImageLoader.Photo) {
        hideMessage()
        canvas.show(photo)
        detailed = photo.detailed
        fit()
    }

    /// The photo showing, read again at full size for zooming in. Only the picture changes, not where it is.
    func showDetail(_ photo: ImageLoader.Photo) {
        guard canvas.hasPhoto, !detailed else { return }
        detailed = true
        let old = canvas.frame.size
        guard old != photo.pixels, old.width > 0, old.height > 0 else { return canvas.show(photo) }
        // The file wasn't quite the size it said (some camera RAW files): keep the same part in view.
        let visible = documentVisibleRect
        let ratio = photo.pixels.width / old.width
        let middle = NSPoint(x: visible.midX * ratio, y: visible.midY * photo.pixels.height / old.height)
        let zoom = magnification / ratio
        canvas.show(photo)
        minMagnification = min(fitScale, zoom)
        magnification = zoom
        scroll(toMiddle: middle)  // setMagnification(_:centeredAt:) keeps a point where it is, not in the middle
        zoomChanged()
    }

    /// Scrolls so `point` on the photo is in the middle of the window, as near as the photo's edges allow.
    private func scroll(toMiddle point: NSPoint) {
        let clip = contentView
        let size = clip.bounds.size
        let wanted = NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        reflectScrolledClipView(clip)
    }

    /// While a photo is read: its thumbnail, blown up to where the photo will be, or else nothing, so the
    /// last photo isn't left showing under the new one's name.
    func showPlaceholder(_ image: NSImage?, pixels: NSSize) {
        hideMessage()
        canvas.clear()
        if let image, pixels.width > 0, pixels.height > 0 {
            canvas.showPlaceholder(image, size: pixels)
        } else {
            canvas.setFrameSize(.zero)
        }
        fit()
    }

    func show(message text: String) {
        canvas.clear()
        canvas.setFrameSize(.zero)  // no zoom left from the last photo: it would stop swipes moving on
        fit()
        message.stringValue = text
        message.isHidden = false
        message.cell?.setAccessibilityElement(true)
        placeMessage()
    }

    /// A hidden message is still read out by VoiceOver, unless its words are taken out of what it sees.
    private func hideMessage() {
        message.isHidden = true
        message.cell?.setAccessibilityElement(false)
    }

    override func tile() {
        super.tile()
        placeMessage()
    }

    /// The message goes in the middle, as wide as its words, and is shortened if the window is narrower.
    private func placeMessage() {
        guard !message.isHidden else { return }
        let size = message.fittingSize
        let width = min(ceil(max(size.width, message.intrinsicContentSize.width)) + 4, max(0, bounds.width - 48))
        let height = ceil(size.height)
        message.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(),
                               width: width, height: height)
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
        zoomChanged()
    }

    private func zoomChanged() {
        window?.invalidateCursorRects(for: self)
        askForDetail()
    }

    /// The cursor is an open hand while the photo is zoomed in and can be dragged around: not over the title
    /// bar, which moves the window.
    override func resetCursorRects() {
        guard isZoomedIn else { return }
        var area = contentView.frame
        if let window { area = area.intersection(convert(window.contentLayoutRect, from: nil)) }
        guard !area.isEmpty else { return }  // no room below the title bar (AppKit refuses a null rect)
        addCursorRect(area, cursor: .openHand)
    }

    /// Asks for the photo at full size once it's zoomed in past the pixels read from it. Asked again when
    /// the photo showing is renamed, as what was asked for under its old name doesn't come.
    func askForDetail() {
        guard canvas.hasPhoto, !detailed, let read = canvas.pixelsAcross, canvas.frame.width > 0 else { return }
        let shown = magnification * (window?.backingScaleFactor ?? 2)  // screen pixels for each photo pixel
        if shown > read / canvas.frame.width * 1.05 { onNeedsDetail?() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        askForDetail()  // moved to a sharper screen
    }

    func zoom(by factor: CGFloat) {
        guard canvas.hasPhoto else { return }
        let visible = documentVisibleRect
        let target = min(maxMagnification, max(fitScale, magnification * factor))
        setMagnification(target, centeredAt: NSPoint(x: visible.midX, y: visible.midY))
        fitted = !isZoomedIn
        zoomChanged()
    }

    private func toggleZoom(at point: NSPoint) {
        guard canvas.hasPhoto else { return }
        if isZoomedIn {
            fit()
        } else {
            setMagnification(min(maxMagnification, max(1, fitScale * 2.5)), centeredAt: point)
            fitted = false
            zoomChanged()
        }
    }

    override func magnify(with event: NSEvent) {
        guard canvas.hasPhoto else { return }
        super.magnify(with: event)
        fitted = !isZoomedIn
        zoomChanged()
    }

    // Clicks beside a photo that doesn't fill the window land here rather than on the photo, and so do
    // clicks on a video: a double-click there zooms in on the nearest part of the photo, and a drag
    // moves a zoomed photo, or else the window.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return showMenu(for: event) }
        keep(event)
        pressedAt = event.clickCount == 1 ? event.locationInWindow : nil
        guard event.clickCount == 2 else { return }
        var point = canvas.convert(event.locationInWindow, from: nil)
        point.x = min(max(point.x, 0), canvas.bounds.width)
        point.y = min(max(point.y, 0), canvas.bounds.height)
        toggleZoom(at: point)
    }

    override func mouseDragged(with event: NSEvent) { dragged(event) }

    override func mouseUp(with event: NSEvent) {
        endPan()
        guard let start = pressedAt else { return }
        pressedAt = nil
        let end = event.locationInWindow
        if hypot(end.x - start.x, end.y - start.y) < 4 { onClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }

    private func showMenu(for event: NSEvent) {
        if let menu = contextMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    private var panning = false

    /// A drag moves a zoomed photo. Otherwise, once the mouse has gone far enough that it isn't a click, it
    /// moves the window, as dragging the title bar does: macOS moves it, and macOS 15 and later snap it to
    /// the left or right edge of the screen or into a corner. The mouse going up may then not come here. A
    /// press that only brings the window to the front doesn't come here, so it doesn't move the window.
    private func dragged(_ event: NSEvent) {
        if isZoomedIn || panning { return pan(with: event) }
        guard let press, let window, !window.styleMask.contains(.fullScreen) else { return }
        let from = press.locationInWindow, to = event.locationInWindow
        guard hypot(to.x - from.x, to.y - from.y) >= 4 else { return }
        self.press = nil
        pressedAt = nil  // not a click
        window.performDrag(with: press)  // with the mouse going down, as AppKit asks
    }

    /// Moves a zoomed photo along with a drag, with a closed hand for a cursor.
    private func pan(with event: NSEvent) {
        guard isZoomedIn else { return }
        if !panning {
            panning = true
            NSCursor.closedHand.push()
        }
        let clip = contentView
        guard clip.frame.width > 0 else { return }
        let scale = clip.bounds.width / clip.frame.width  // photo pixels for each point on screen
        var origin = clip.bounds.origin
        origin.x -= event.deltaX * scale
        origin.y += event.deltaY * scale
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        reflectScrolledClipView(clip)
    }

    /// Keeps the mouse going down, for moving the window if it turns into a drag. Not in full screen, where
    /// the window doesn't move: such a press could otherwise move it after it has left full screen.
    private func keep(_ event: NSEvent) {
        press = window?.styleMask.contains(.fullScreen) == false ? event : nil
    }

    private func endPan() {
        press = nil
        guard panning else { return }
        panning = false
        NSCursor.pop()
    }

    /// A two-finger double tap on the trackpad.
    override func smartMagnify(with event: NSEvent) {
        toggleZoom(at: canvas.convert(event.locationInWindow, from: nil))
    }

    /// The window changed size, for example on entering or leaving full screen: fit the photo again, or,
    /// if it's zoomed in, let it zoom back out as far as the new size fits.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if fitted || !isZoomedIn {
            fit()
        } else {
            minMagnification = fitScale
            zoomChanged()
        }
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
        if event.phase.isEmpty {
            // A mouse that scrolls smoothly sends no start or end: a pause ends one turn of its wheel.
            if event.timestamp - lastSmoothScroll > 0.3 { swipe = 0; swiped = false }
            lastSmoothScroll = event.timestamp
        }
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
    var onPress: ((NSEvent) -> Void)?
    var onDrag: ((NSEvent) -> Void)?
    var onDragEnd: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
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

    /// Whether a photo is showing, rather than nothing or a stand-in.
    private(set) var hasPhoto = false

    /// How many pixels across the still picture showing has: fewer than the photo's when it was shrunk.
    var pixelsAcross: CGFloat? { still.map { CGFloat($0.width) } }

    func show(_ photo: ImageLoader.Photo) {
        hasPhoto = true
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

    /// A stand-in, `image` stretched to the photo's `size`, until the photo is read.
    func showPlaceholder(_ image: NSImage, size: NSSize) {
        clear()
        setFrameSize(size)
        still = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        needsDisplay = true
    }

    func clear() {
        still = nil
        player.image = nil
        player.isHidden = true
        needsDisplay = true
        hasPhoto = false
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {  // a Control-click is a right-click
            if let menu = onMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        onPress?(event)
        if event.clickCount == 2 { onDoubleClick?(convert(event.locationInWindow, from: nil)) }
    }

    /// Dragging moves around a zoomed photo, or else moves the window.
    override func mouseDragged(with event: NSEvent) { onDrag?(event) }
    override func mouseUp(with event: NSEvent) { onDragEnd?() }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
}

/// An image view that lets clicks through to the photo under it.
final class PassThroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
