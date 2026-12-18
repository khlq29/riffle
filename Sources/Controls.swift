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
