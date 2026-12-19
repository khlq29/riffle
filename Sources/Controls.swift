import AppKit

/// The viewer's window. It hands keys to the viewer before the photo view would use them to scroll,
/// and reports the mouse moving, which brings back the controls.
final class ViewerWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    var onMouseMoved: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey?(event) == true { return }
        if event.type == .mouseMoved { onMouseMoved?() }
        super.sendEvent(event)
    }
}

/// The window's content view, under the photo and the controls. Outside full screen the photo leaves
/// presses of the left button under the title bar to the title bar (see PhotoView.hitTest), so they come
/// here, and dragging them moves the window. A double-click there does what a double-click on a title
/// bar does in any app. AppKit does that only for a title bar it draws, not for a transparent one like
/// this window's, so it's done here.
final class ContentView: NSView {
    override func mouseDown(with event: NSEvent) {
        // the second press of a double-click doesn't also move the window, unless the double-click does nothing
        if event.clickCount == 2, let window, !window.styleMask.contains(.fullScreen),
           !event.modifierFlags.contains(.control),
           event.locationInWindow.y >= window.contentLayoutRect.maxY,
           TitleBarDoubleClick.chosen().perform(on: window) { return }
        super.mouseDown(with: event)
    }
}

/// What a double-click on a window's title bar does: what System Settings > Desktop & Dock says, read as
/// AppKit reads it for the title bars it draws (macOS 27). Control-double-clicks do nothing.
enum TitleBarDoubleClick: Equatable {
    case fill, zoom, minimize, nothing

    /// From "AppleActionOnDoubleClick", which AppKit sets to "Maximize" (zoom) until it's chosen, or else
    /// from "AppleMiniaturizeOnDoubleClick", the setting before it. A value AppKit doesn't know means fill.
    static func chosen(from defaults: UserDefaults = .standard) -> TitleBarDoubleClick {
        switch defaults.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": return .minimize
        case "Maximize": return .zoom
        case "None": return .nothing
        case .some: return .fill
        case nil: return defaults.integer(forKey: "AppleMiniaturizeOnDoubleClick") != 0 ? .minimize : .fill
        }
    }

    /// Does it to the window, and says whether it did anything.
    func perform(on window: NSWindow) -> Bool {
        switch self {
        case .nothing:
            return false
        case .minimize:
            // as AppKit does: only if the window can be minimized (it would beep otherwise)
            guard window.standardWindowButton(.miniaturizeButton)?.isEnabled == true else { return false }
            window.performMiniaturize(nil)
        case .zoom:
            window.performZoom(nil)
        case .fill:
            // Fill came with macOS 15, which tiles the window to fill the screen, as Window > Fill does. AppKit
            // has no public call for it, so this uses the one its own title bars use. Before macOS 15, zoom.
            let fill = NSSelectorFromString("_zoomFill:")
            if window.responds(to: fill) { window.perform(fill, with: nil) } else { window.performZoom(nil) }
        }
        return true
    }
}

/// A round glass button with a chevron, at the side of the photo.
final class ArrowButton: NSView {
    var onClick: (() -> Void)?
    static let size: CGFloat = 46

    init(next: Bool) {
        super.init(frame: .zero)
        let symbol = NSImage(systemSymbolName: next ? "chevron.right" : "chevron.left",
                             accessibilityDescription: next ? "Next photo" : "Previous photo") ?? NSImage()
        let icon = NSImageView(image: symbol)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(icon)
        icon.centerXAnchor.constraint(equalTo: content.centerXAnchor, constant: next ? 1 : -1).isActive = true
        icon.centerYAnchor.constraint(equalTo: content.centerYAnchor).isActive = true

        let panel = glassPanel(around: content, cornerRadius: Self.size / 2)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: Self.size),
            heightAnchor.constraint(equalToConstant: Self.size),
        ])
        // One button for VoiceOver, which it can press, rather than a picture of a chevron.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(next ? "Next photo" : "Previous photo")
        icon.setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The whole button takes the click, not the glass or the chevron in it; but not while it's hidden,
    /// when clicks go through to the photo under it.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func accessibilityChildren() -> [Any]? { [] }  // the chevron is part of the button

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// A shade for the window's title bar, which lies over the top of the photo. It's clear, so the photo shows
/// through, until the pointer is over the title bar; then it darkens, as a title bar. It lets presses
/// through, so dragging there moves the window, and on macOS 15 and later, dragging it to the left or
/// right edge of the screen or into a corner snaps it there.
final class TitleBarShade: NSVisualEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        alphaValue = 0
        setAccessibilityElement(false)
        // darker than the blur alone, whatever the photo under it
        let tint = NSView(frame: bounds)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        fade(to: 1)
    }

    override func mouseExited(with event: NSEvent) { fade(to: 0) }

    /// Dark if the pointer is over the title bar, else clear. For when the title bar comes to a pointer that
    /// isn't moving, or leaves it, which the pointer doesn't tell: the window leaving full screen, or being
    /// resized, zoomed, tiled or moved.
    func sync() {
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return clear() }
        fade(to: bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) ? 1 : 0)
    }

    /// Clear at once: full screen has no title bar.
    func clear() {
        goal = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().alphaValue = 0
        }
    }

    private var goal: CGFloat = 0  // the alpha the shade is fading to

    private func fade(to alpha: CGFloat) {
        guard alpha != goal else { return }
        goal = alpha
        NSAnimationContext.runAnimationGroup { context in
            context.duration = alpha > 0 ? 0.15 : 0.3
            animator().alphaValue = alpha
        }
    }
}
