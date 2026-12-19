import AppKit
import AVFoundation

/// Where a video plays, fitted to the window. Until its first frame is ready, its thumbnail stands in.
/// Clicks, swipes and right-clicks go through it to the photo view under it.
final class VideoView: NSView {
    private let poster = CALayer()
    private var picture = AVPlayerLayer()
    private var ready: NSKeyValueObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        poster.contentsGravity = .resizeAspect
        picture.videoGravity = .resizeAspect
        layer?.addSublayer(poster)
        layer?.addSublayer(picture)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows `player`'s picture, with `still` until its first frame is ready; nil shows nothing.
    func show(_ player: AVPlayer?, still: NSImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.player = nil
        if player != nil {
            // A layer of its own for each video: one that has played a video with sound never shows the
            // picture of a video without sound.
            picture.removeFromSuperlayer()
            picture = AVPlayerLayer()
            picture.videoGravity = .resizeAspect
            picture.frame = bounds
            layer?.addSublayer(picture)
            picture.player = player
        }
        poster.contents = player == nil ? nil : still
        poster.isHidden = false
        CATransaction.commit()
        ready = picture.observe(\.isReadyForDisplay) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async { self?.poster.isHidden = true }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        poster.frame = bounds
        picture.frame = bounds
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The controls of the video showing, on a glass bar like the strip's: play or pause, where it's got to,
/// which can be dragged, and the sound on or off.
final class VideoBar: NSView {
    var onPlayPause: (() -> Void)?
    var onSeek: ((Double, Bool) -> Void)?  // to a time in seconds; true once the slider is let go
    var onHold: ((Bool) -> Void)?          // true when the slider is taken hold of, false when it's let go
    var onMute: (() -> Void)?
    private let play = NSButton()
    private let mute = NSButton()
    private let slider = TimeSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let elapsed = NSTextField(labelWithString: "0:00")
    private let total = NSTextField(labelWithString: "0:00")
    private var duration = 0.0
    /// Whether the slider is held, so the time playing doesn't move it under the pointer.
    private(set) var seeking = false
    private var held = false  // the mouse is holding the slider

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (button, action) in [(play, #selector(playClicked)), (mute, #selector(muteClicked))] {
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.imagePosition = .imageOnly
            button.contentTintColor = .white
            button.target = self
            button.action = action
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slid)
        slider.setAccessibilityLabel("Position")
        slider.onGrab = { [weak self] in
            self?.held = true
            self?.onHold?(true)
        }
        slider.onLetGo = { [weak self] in self?.letGo() }
        for label in [elapsed, total] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let row = NSStackView(views: [play, elapsed, slider, total, mute])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 14)
        let panel = glassPanel(around: row, cornerRadius: 20)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 40),
            slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            // as wide as the length, so the slider doesn't move under the pointer when the time gains a digit
            elapsed.widthAnchor.constraint(greaterThanOrEqualTo: total.widthAnchor),
        ])
        elapsed.alignment = .right
        setPlaying(false)
        setMuted(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func setPlaying(_ playing: Bool) {
        let name = playing ? "pause.fill" : "play.fill"
        let title = playing ? "Pause" : "Play"
        play.image = NSImage(systemSymbolName: name, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        play.setAccessibilityLabel(title)
    }

    func setMuted(_ muted: Bool) {
        let name = muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        let title = muted ? "Turn Sound On" : "Turn Sound Off"
        mute.image = NSImage(systemSymbolName: name, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        mute.setAccessibilityLabel(title)
    }

    /// Where the video has got to, and how long it is, in seconds.
    func setTime(_ time: Double, of length: Double) {
        // no longer than the clock shows: AVFoundation hangs going to a time past about 2.3e18 s
        duration = length.isFinite && length > 0 ? min(length, 35_999_999) : 0
        total.stringValue = Self.clock(duration > 0 ? max(1, duration) : 0)  // not 0:00 for under a second
        guard !seeking else { return }
        elapsed.stringValue = Self.clock(min(time, duration))
        slider.maxValue = max(duration, 0.001)
        slider.doubleValue = min(max(0, time), duration)
        describePosition()
    }

    /// What VoiceOver says the slider is at: 1:05 of 3:07.
    private func describePosition() {
        slider.cell?.setAccessibilityValueDescription(
            "\(Self.clock(slider.doubleValue)) of \(Self.clock(duration > 0 ? max(1, duration) : 0))")
    }

    /// 0:42, 3:07 or 1:02:09.
    static func clock(_ seconds: Double) -> String {
        // a damaged file can say it's any length: no more than 9,999 hours is shown
        let whole = seconds.isFinite ? Int(min(max(0, seconds), 35_999_999).rounded(.down)) : 0
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    @objc private func playClicked() { onPlayPause?() }
    @objc private func muteClicked() { onMute?() }

    @objc private func slid() {
        // Held by the mouse: go there roughly, and don't let the time playing move it under the pointer.
        // Let go, or moved some other way, as by VoiceOver: go exactly there.
        let event = NSApp.currentEvent?.type
        seeking = held && (event == .leftMouseDown || event == .leftMouseDragged)  // not a mouse event left over
        elapsed.stringValue = Self.clock(slider.doubleValue)
        describePosition()
        onSeek?(slider.doubleValue, !seeking)
    }

    /// The mouse let go of the slider, though the slider may not have said so.
    private func letGo() {
        held = false
        if seeking {
            seeking = false
            onSeek?(slider.doubleValue, true)
        }
        onHold?(false)
    }
}

/// The slider of where a video has got to. A press on it lasts until the mouse goes up.
private final class TimeSlider: NSSlider {
    var onGrab: (() -> Void)?
    var onLetGo: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onGrab?()
        super.mouseDown(with: event)  // follows the mouse until it's let go
        onLetGo?()
    }
}

/// A video showing: plays it in a VideoView, keeps its VideoBar up to date, and says when it's ready
/// to play, with its size and length, or that it can't be played.
final class VideoPlayback {
    let url: URL
    let player: AVPlayer
    private weak var bar: VideoBar?
    private var watching: [NSKeyValueObservation] = []
    private var ticks: Any?
    private var ended: NSObjectProtocol?
    private(set) var isReady = false
    /// Whether it has a picture, and sound: known once it's ready to play.
    private(set) var hasPictureTrack = false
    private(set) var hasSound = false
    /// Whether it was playing when the slider was taken hold of: it plays on once the slider is let go.
    private var playsAfterHold = false
    var onReady: ((_ size: NSSize, _ seconds: Double) -> Void)?
    var onFailed: (() -> Void)?
    /// The picture's size, when it comes only after the video was ready to play.
    var onPicture: ((_ size: NSSize) -> Void)?

    init(_ url: URL, bar: VideoBar, muted: Bool) {
        self.url = url
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        player.isMuted = muted
        self.bar = bar
        bar.setMuted(muted)
        bar.setPlaying(true)
        bar.setTime(0, of: 0)
        watching.append(item.observe(\.status) { [weak self] item, _ in
            DispatchQueue.main.async { self?.statusChanged(item) }
        })
        watching.append(item.observe(\.presentationSize) { [weak self] item, _ in
            DispatchQueue.main.async { self?.sizeChanged(item) }
        })
        watching.append(player.observe(\.timeControlStatus) { [weak self] player, _ in
            DispatchQueue.main.async { self?.bar?.setPlaying(player.timeControlStatus != .paused) }
        })
        ticks = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            self?.tick()
        }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                       queue: .main) { [weak self] _ in self?.tick() }
        player.play()
    }

    deinit { stop() }

    private func statusChanged(_ item: AVPlayerItem) {
        switch item.status {
        case .readyToPlay where !isReady:
            isReady = true
            let kinds = item.tracks.compactMap { $0.assetTrack?.mediaType }
            hasPictureTrack = kinds.contains(.video) || kinds.contains(.muxed)
            hasSound = kinds.contains(.audio) || kinds.contains(.muxed)
            tick()
            onReady?(item.presentationSize, item.duration.seconds)
        case .failed:
            onFailed?()
        default:
            break
        }
    }

    private func sizeChanged(_ item: AVPlayerItem) {
        let size = item.presentationSize
        guard isReady, size.width > 0, size.height > 0 else { return }
        onPicture?(size)
    }

    private func tick() {
        guard let item = player.currentItem else { return }
        bar?.setTime(player.currentTime().seconds, of: item.duration.seconds)
    }

    /// Shows where it has got to on the bar now, as after the bar was let go of for another video.
    func showTime() { tick() }

    /// Plays or pauses; at the end, plays it again from the start.
    func playOrPause() {
        if player.timeControlStatus != .paused {
            player.pause()
            return
        }
        if let item = player.currentItem, item.duration.isNumeric,
           player.currentTime().seconds >= item.duration.seconds - 0.05 {
            player.seek(to: .zero)
        }
        player.play()
    }

    /// The slider is held: the video holds still where the knob is, rather than play on under it.
    func hold() {
        playsAfterHold = player.timeControlStatus != .paused
        player.pause()
    }

    /// The slider is let go: the video plays on if it was playing when the slider was taken hold of.
    func letGo() {
        guard playsAfterHold else { return }
        playsAfterHold = false
        player.play()
    }

    /// Goes to `seconds`: roughly while the slider is dragged, so it keeps up, and exactly where it's let go.
    func seek(to seconds: Double, exactly: Bool) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        let slack = exactly ? CMTime.zero : CMTime(value: 1, timescale: 4)
        player.seek(to: time, toleranceBefore: slack, toleranceAfter: slack)
    }

    var isMuted: Bool {
        get { player.isMuted }
        set {
            player.isMuted = newValue
            bar?.setMuted(newValue)
        }
    }

    /// Stops it for good, and lets go of the file.
    func stop() {
        watching.removeAll()
        if let ticks { player.removeTimeObserver(ticks) }
        ticks = nil
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        onReady = nil
        onFailed = nil
        onPicture = nil
    }
}
