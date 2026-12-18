import AppKit

/// A rounded panel of Apple's glass, as macOS 26 and newer draw it, holding `content`. Before macOS 26
/// it is the frosted blur macOS used until then.
func glassPanel(around content: NSView, cornerRadius: CGFloat) -> NSView {
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        return glass
    }
    let blur = NSVisualEffectView()
    blur.material = .hudWindow
    blur.blendingMode = .withinWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = cornerRadius
    blur.layer?.cornerCurve = .continuous
    blur.layer?.masksToBounds = true
    content.translatesAutoresizingMaskIntoConstraints = false
    blur.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
        content.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
        content.topAnchor.constraint(equalTo: blur.topAnchor),
        content.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
    ])
    return blur
}
