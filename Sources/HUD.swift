import AppKit

enum SizePreset: CaseIterable {
    case small, medium, large

    var size: NSSize {
        switch self {
        case .small: return NSSize(width: 320, height: 180)
        case .medium: return NSSize(width: 480, height: 270)
        case .large: return NSSize(width: 640, height: 360)
        }
    }

    var short: String {
        switch self {
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        }
    }

    var menuTitle: String {
        let s = size
        switch self {
        case .small: return "Small (\(Int(s.width))x\(Int(s.height)))"
        case .medium: return "Medium (\(Int(s.width))x\(Int(s.height)))"
        case .large: return "Large (\(Int(s.width))x\(Int(s.height)))"
        }
    }
}

@MainActor
protocol HUDDelegate: AnyObject {
    func hudDidPickSize(_ preset: SizePreset)
    func hudDidChangeOpacity(_ value: CGFloat)
    func hudDidRequestURL()
    func hudDidRequestClickThrough()
    func hudDidRequestClose()
}

// MARK: - Small controls that respond to the first click in a non-activating panel

final class HUDButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class HUDSlider: NSSlider {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Any empty area of the bar (and the explicit grip) drags the window.
class DragAreaView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

final class DragHandleView: DragAreaView {
    private let icon = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Drag")
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalToConstant: 22),
        ])
        toolTip = "Drag to move"
    }

    required init?(coder: NSCoder) { fatalError() }

    // Let mouse events on the icon fall through to this view.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
}

// MARK: - Top hover bar

final class HUDView: NSVisualEffectView {
    weak var delegate: HUDDelegate?
    private let slider = HUDSlider(value: 1, minValue: 0.2, maxValue: 1.0, target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)

        let handle = DragHandleView()
        let spacer = DragAreaView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        var sizeButtons: [NSView] = []
        for (i, p) in SizePreset.allCases.enumerated() {
            let b = textButton(p.short, tag: i, action: #selector(sizeClicked(_:)))
            b.toolTip = p.menuTitle
            sizeButtons.append(b)
        }

        slider.target = self
        slider.action = #selector(sliderChanged(_:))
        slider.isContinuous = true
        slider.controlSize = .mini
        slider.toolTip = "Opacity"
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        let pref = slider.widthAnchor.constraint(equalToConstant: 96)
        pref.priority = .defaultLow
        pref.isActive = true
        slider.setContentCompressionResistancePriority(.init(200), for: .horizontal)

        let opacityIcon = NSImageView(image: NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Opacity")!)
        opacityIcon.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        opacityIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)

        let url = iconButton("link", tip: "Load YouTube URL (Cmd+V pastes clipboard)", action: #selector(urlClicked))
        let ghost = iconButton("cursorarrow.rays", tip: "Ghost mode: clicks pass through. Turn off from the menu bar icon.", action: #selector(ghostClicked))
        let close = iconButton("xmark", tip: "Hide and pause (Esc). Inset stays in the menu bar; Control+Option+Command+H brings it back.", action: #selector(closeClicked))

        let views: [NSView] = [handle, spacer] + sizeButtons + [opacityIcon, slider, url, ghost, close]
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.setCustomSpacing(8, after: sizeButtons.last!)
        stack.setCustomSpacing(8, after: slider)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            handle.heightAnchor.constraint(equalTo: stack.heightAnchor),
            spacer.heightAnchor.constraint(equalTo: stack.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    func setOpacity(_ v: CGFloat) { slider.doubleValue = Double(v) }

    private func textButton(_ title: String, tag: Int, action: Selector) -> HUDButton {
        let b = HUDButton(title: title, target: self, action: action)
        b.isBordered = false
        b.tag = tag
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        ])
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }

    private func iconButton(_ symbol: String, tip: String, action: Selector) -> HUDButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!
        let b = HUDButton(image: img, target: self, action: action)
        b.isBordered = false
        b.contentTintColor = .white
        b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        b.toolTip = tip
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }

    @objc private func sizeClicked(_ sender: NSButton) {
        delegate?.hudDidPickSize(SizePreset.allCases[sender.tag])
    }
    @objc private func sliderChanged(_ sender: NSSlider) { delegate?.hudDidChangeOpacity(CGFloat(sender.doubleValue)) }
    @objc private func urlClicked() { delegate?.hudDidRequestURL() }
    @objc private func ghostClicked() { delegate?.hudDidRequestClickThrough() }
    @objc private func closeClicked() { delegate?.hudDidRequestClose() }
}

// MARK: - Inline URL entry bar (drops down under the HUD)

final class URLBarView: NSVisualEffectView, NSTextFieldDelegate {
    let field = NSTextField()
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 7

        field.placeholderString = "YouTube URL or video ID"
        field.font = .systemFont(ofSize: 12)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.target = self
        field.action = #selector(submit)
        field.delegate = self

        let go = HUDButton(image: NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")!,
                           target: self, action: #selector(submit))
        go.isBordered = false
        go.contentTintColor = .white
        go.toolTip = "Play (Return)"

        let stack = NSStackView(views: [field, go])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func submit() { onSubmit?(field.stringValue) }

    func flashError() {
        field.textColor = .systemRed
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = [0, -6, 6, -4, 4, 0]
        anim.duration = 0.3
        layer?.add(anim, forKey: "shake")
    }

    func controlTextDidChange(_ obj: Notification) { field.textColor = .labelColor }
}

// MARK: - Playback error overlay

final class ErrorOverlayView: NSView {
    var onOpen: (() -> Void)?
    var onSkip: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let label = NSTextField(wrappingLabelWithString: "")
    private let skipButton = NSButton(title: "Skip", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.05, alpha: 0.92).cgColor
        appearance = NSAppearance(named: .darkAqua)

        label.alignment = .center
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = NSColor(white: 0.9, alpha: 1)

        let open = NSButton(title: "Open on YouTube", target: self, action: #selector(openTapped))
        open.bezelStyle = .rounded
        open.keyEquivalent = "\r"
        skipButton.target = self
        skipButton.action = #selector(skipTapped)
        skipButton.bezelStyle = .rounded
        let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismissTapped))
        dismiss.bezelStyle = .rounded

        let buttons = NSStackView(views: [open, skipButton, dismiss])
        buttons.spacing = 8
        let stack = NSStackView(views: [label, buttons])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(message: String, canSkip: Bool) {
        label.stringValue = message + (canSkip ? "\nSkipping to the next queued video..." : "")
        skipButton.isHidden = !canSkip
    }

    @objc private func openTapped() { onOpen?() }
    @objc private func skipTapped() { onSkip?() }
    @objc private func dismissTapped() { onDismiss?() }
}

// MARK: - Bottom-right resize grip (fallback for edge resizing; locked to 16:9)

final class ResizeGripView: NSView {
    var aspect: CGFloat = 16.0 / 9.0
    var minWidth: CGFloat = 320
    var onResizeEnd: (() -> Void)?
    private var startMouse: NSPoint = .zero
    private var startFrame: NSRect = .zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.7).setStroke()
        let p = NSBezierPath()
        p.lineWidth = 1.2
        for i in 1...3 {
            let o = CGFloat(i) * 4
            p.move(to: NSPoint(x: bounds.maxX - o - 2, y: 2))
            p.line(to: NSPoint(x: bounds.maxX - 2, y: o + 2))
        }
        p.stroke()
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        if #available(macOS 15.0, *) {
            cursor = NSCursor.frameResize(position: .bottomRight, directions: .all)
        } else {
            cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startFrame = window?.frame ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let m = NSEvent.mouseLocation
        let dx = m.x - startMouse.x
        let dy = startMouse.y - m.y  // dragging down grows
        let maxW = window.screen?.visibleFrame.width ?? 4000
        let w = min(max(startFrame.width + max(dx, dy * aspect), minWidth), maxW).rounded()
        let h = (w / aspect).rounded()
        let f = NSRect(x: startFrame.minX, y: startFrame.maxY - h, width: w, height: h)
        window.setFrame(f, display: true)
    }

    override func mouseUp(with event: NSEvent) { onResizeEnd?() }
}
