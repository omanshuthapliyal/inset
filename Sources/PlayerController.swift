import AppKit
import WebKit

/// Borderless panel that can still take keyboard focus (needed for shortcuts and the URL field)
/// without activating the app, so full-screen apps underneath keep their Space.
final class PiPPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum Corner: String, CaseIterable {
    case topLeft = "tl", topRight = "tr", bottomLeft = "bl", bottomRight = "br"

    var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

@MainActor
final class PlayerController: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, HUDDelegate {
    static let aspect: CGFloat = 16.0 / 9.0
    static let minWidth: CGFloat = 320
    static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"

    private static let hudHeight: CGFloat = 28
    private static let hideDelay: TimeInterval = 1.5
    private static let snapMargin: CGFloat = 16

    let panel: PiPPanel
    private let webView: WKWebView
    private let hud = HUDView()
    private let urlBar = URLBarView()
    private let grip = ResizeGripView()
    private let errorOverlay = ErrorOverlayView()

    // Playback
    private(set) var current: YouTubeMedia?
    private(set) var status = PlaybackStatus()
    private(set) var queue: [YouTubeMedia] = []
    private var history: [YouTubeMedia] = []
    private(set) var apiReady = false
    private(set) var lastError: (code: Int, message: String)?
    private var lastResumeSave = Date.distantPast
    private var advanceScheduled = false
    private var pausedForHide = false

    // Window state
    private(set) var clickThrough = false
    var onStateChange: (() -> Void)?

    private var hoverTimer: Timer?
    private var lastMouse: NSPoint = .zero
    private var lastActivity = Date.distantPast
    private var hudVisible = false
    private var urlBarVisible = false
    private var lastDodge = Date.distantPast

    override init() {
        panel = PiPPanel(contentRect: Self.initialFrame(),
                         styleMask: [.borderless, .resizable, .nonactivatingPanel],
                         backing: .buffered, defer: false)

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        config.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(frame: .zero, configuration: config)

        super.init()

        config.userContentController.add(self, name: "inset")
        configurePanel()
        buildViews()

        let savedOpacity = UserDefaults.standard.object(forKey: "opacity") as? Double ?? 1.0
        setOpacity(CGFloat(savedOpacity))

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(frameChanged), name: NSWindow.didMoveNotification, object: panel)
        nc.addObserver(self, selector: #selector(frameChanged), name: NSWindow.didEndLiveResizeNotification, object: panel)

        let t = Timer(timeInterval: 0.1, target: self, selector: #selector(hoverTick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    // MARK: Setup

    private func configurePanel() {
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.aspectRatio = NSSize(width: 16, height: 9)
        panel.minSize = NSSize(width: Self.minWidth, height: Self.minWidth / Self.aspect)
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .utilityWindow
        panel.title = "Inset"
    }

    private func buildViews() {
        let root = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 10
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.autoresizesSubviews = true
        panel.contentView = root

        webView.customUserAgent = Self.safariUA
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .black
        webView.frame = root.bounds
        webView.autoresizingMask = [.width, .height]
        root.addSubview(webView)

        errorOverlay.frame = root.bounds
        errorOverlay.autoresizingMask = [.width, .height]
        errorOverlay.isHidden = true
        errorOverlay.onOpen = { [weak self] in self?.openInBrowser() }
        errorOverlay.onSkip = { [weak self] in self?.next() }
        errorOverlay.onDismiss = { [weak self] in self?.errorOverlay.isHidden = true }
        root.addSubview(errorOverlay)

        let b = root.bounds
        hud.frame = NSRect(x: 0, y: b.height - Self.hudHeight, width: b.width, height: Self.hudHeight)
        hud.autoresizingMask = [.width, .minYMargin]
        hud.delegate = self
        hud.alphaValue = 0
        hud.isHidden = true
        root.addSubview(hud)

        urlBar.frame = NSRect(x: 8, y: b.height - Self.hudHeight - 40, width: b.width - 16, height: 34)
        urlBar.autoresizingMask = [.width, .minYMargin]
        urlBar.isHidden = true
        urlBar.onSubmit = { [weak self] text in self?.submitURL(text) }
        root.addSubview(urlBar)

        grip.frame = NSRect(x: b.width - 18, y: 0, width: 18, height: 18)
        grip.autoresizingMask = [.minXMargin, .maxYMargin]
        grip.aspect = Self.aspect
        grip.minWidth = Self.minWidth
        grip.onResizeEnd = { [weak self] in self?.frameChanged() }
        grip.alphaValue = 0
        grip.isHidden = true
        grip.toolTip = "Drag to resize (16:9)"
        root.addSubview(grip)
    }

    private static func initialFrame() -> NSRect {
        if let s = UserDefaults.standard.string(forKey: "frame") {
            let r = NSRectFromString(s)
            if r.width >= minWidth, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r) }) {
                return NSRect(x: r.minX, y: r.minY, width: r.width, height: (r.width / aspect).rounded())
            }
        }
        let size = SizePreset.medium.size
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: vf.maxX - size.width - 24, y: vf.minY + 24, width: size.width, height: size.height)
    }

    // MARK: Showing / hiding

    var isShown: Bool { panel.isVisible }

    func show() {
        panel.orderFrontRegardless()
        if pausedForHide {
            pausedForHide = false
            play()
        }
        onStateChange?()
    }

    /// Hiding pauses playback; showing again resumes it.
    func hide() {
        if status.isPlaying {
            pausedForHide = true
            pause()
        }
        hideURLBar()
        panel.orderOut(nil)
        onStateChange?()
    }

    func toggleVisible() { isShown ? hide() : show() }

    // MARK: Loading

    func showPlaceholder() {
        current = nil
        apiReady = false
        status = PlaybackStatus()
        errorOverlay.isHidden = true
        webView.loadHTMLString(PlayerHTML.placeholder, baseURL: PlayerHTML.baseURL)
        onStateChange?()
    }

    @discardableResult
    func open(_ input: String, fromStart: Bool = false) -> Bool {
        guard let media = YouTubeParser.parse(input) else { return false }
        play(media, fromStart: fromStart)
        return true
    }

    func play(_ media: YouTubeMedia, fromStart: Bool = false, recordHistory: Bool = true) {
        if recordHistory, let cur = current {
            saveResumePosition(force: true)
            history.append(cur)
            if history.count > 50 { history.removeFirst() }
        }
        var m = media
        if m.start == nil, !fromStart, Settings.resumePlayback, let id = m.videoID {
            m.start = ResumeStore.position(for: id)
        }
        current = m
        apiReady = false
        advanceScheduled = false
        pausedForHide = false
        status = PlaybackStatus()
        status.videoID = m.videoID ?? ""
        lastError = nil
        errorOverlay.isHidden = true
        webView.loadHTMLString(PlayerHTML.page(for: m), baseURL: PlayerHTML.baseURL)
        show()
        onStateChange?()
    }

    @discardableResult
    func loadFromClipboard() -> Bool {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        if open(text) { return true }
        NSSound.beep()
        return false
    }

    // MARK: Queue

    func enqueue(_ media: YouTubeMedia) {
        if current == nil {
            play(media)
        } else {
            queue.append(media)
            onStateChange?()
        }
    }

    func clearQueue() {
        queue.removeAll()
        onStateChange?()
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
        onStateChange?()
    }

    func playQueued(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let m = queue.remove(at: index)
        play(m)
    }

    /// Next item in the YouTube playlist, then the local queue. Returns false if there is nothing next.
    @discardableResult
    func next() -> Bool {
        if status.playlistLength > 0 && status.playlistIndex >= 0 && status.playlistIndex < status.playlistLength - 1 {
            return js("next")
        }
        guard !queue.isEmpty else { return false }
        play(queue.removeFirst())
        return true
    }

    @discardableResult
    func previous() -> Bool {
        if status.time > 3 { return js("seek", 0) }
        if status.playlistIndex > 0 { return js("prev") }
        guard let prev = history.popLast() else { return js("seek", 0) }
        if let cur = current { queue.insert(cur, at: 0) }
        play(prev, recordHistory: false)
        return true
    }

    // MARK: Transport (IFrame API)

    @discardableResult func play() -> Bool { js("play") }
    @discardableResult func pause() -> Bool { js("pause") }
    @discardableResult func togglePlay() -> Bool { status.isPlaying ? pause() : play() }
    @discardableResult func seek(to seconds: Double) -> Bool { js("seek", seconds) }
    @discardableResult func seek(by seconds: Double) -> Bool { js("seekBy", seconds) }
    @discardableResult func setRate(_ r: Double) -> Bool { js("rate", min(max(r, 0.25), 2.0)) }
    @discardableResult func setVolume(_ v: Int) -> Bool { js("volume", Double(min(max(v, 0), 100))) }
    @discardableResult func setMuted(_ on: Bool) -> Bool { js(on ? "mute" : "unmute") }

    @discardableResult
    private func js(_ name: String, _ arg: Double? = nil) -> Bool {
        guard apiReady else { return false }
        dbg("js \(name) \(arg.map { String($0) } ?? "")")
        let a = arg.map { String($0) } ?? "null"
        webView.evaluateJavaScript("window.inset && window.inset.cmd('\(name)', \(a))", completionHandler: nil)
        return true
    }

    /// Watch URL at the current position, for handing off to the browser.
    var currentWatchURL: URL? {
        guard var m = current else { return nil }
        if !status.videoID.isEmpty { m.videoID = status.videoID }
        let t = Int(status.time)
        return m.watchURL(at: t > 0 ? t : nil)
    }

    func openInBrowser() {
        guard let url = currentWatchURL else { return }
        pause()
        NSWorkspace.shared.open(url)
    }

    private func saveResumePosition(force: Bool = false) {
        guard Settings.resumePlayback, !status.videoID.isEmpty, status.duration > 0 else { return }
        guard force || Date().timeIntervalSince(lastResumeSave) > 5 else { return }
        lastResumeSave = Date()
        ResumeStore.save(id: status.videoID, position: status.time, duration: status.duration)
    }

    // MARK: Script messages

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let type = m["type"] as? String else { return }
        switch type {
        case "ready":
            dbg("ready")
            apiReady = true
            onStateChange?()
        case "tick":
            let wasState = status.state
            status.update(from: m)
            if status.state != wasState { dbg("state \(wasState) -> \(status.state) t=\(status.time)") }
            if status.isPlaying { saveResumePosition() }
            if status.state == 2 && wasState != 2 { saveResumePosition(force: true) }
            if status.state == 0 && wasState != 0 { handleEnded() }
            onStateChange?()
        case "autoplayStalled":
            dbg("autoplay stalled in state \((m["state"] as? NSNumber)?.intValue ?? 0); sending play")
            if isShown { play() }
        case "error":
            let code = (m["code"] as? NSNumber)?.intValue ?? -1
            dbg("error \(code)")
            showError(code: code)
        default:
            break
        }
    }

    private func handleEnded() {
        if !status.videoID.isEmpty { ResumeStore.clear(id: status.videoID) }
        let inPlaylistMiddle = status.playlistLength > 0 && status.playlistIndex < status.playlistLength - 1
        guard !inPlaylistMiddle, !queue.isEmpty, !advanceScheduled else { return }
        advanceScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.advanceScheduled else { return }
            self.advanceScheduled = false
            self.next()
        }
    }

    private func showError(code: Int) {
        let msg: String
        switch code {
        case 101, 150:
            msg = "The owner of this video does not allow it to be played outside YouTube."
        case 152, 153:
            msg = "YouTube rejected the embed (error \(code))."
        case 100:
            msg = "This video is unavailable, private or removed."
        case 2:
            msg = "That link has an invalid video ID."
        case 5:
            msg = "This video cannot be played in an embedded player."
        default:
            msg = "YouTube could not play this video (error \(code))."
        }
        lastError = (code, msg)
        onStateChange?()
        errorOverlay.configure(message: msg, canSkip: !queue.isEmpty)
        errorOverlay.isHidden = false
        if !queue.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, !self.errorOverlay.isHidden else { return }
                self.next()
            }
        }
    }

    // MARK: Size, position & opacity

    func setSize(width: CGFloat, animate: Bool = true) {
        let screen = panel.screen ?? NSScreen.main
        let vf = screen?.visibleFrame
        let maxW = vf?.width ?? 4000
        let w = min(max(width, Self.minWidth), maxW).rounded()
        let h = (w / Self.aspect).rounded()
        var f = panel.frame
        let top = f.maxY
        f.size = NSSize(width: w, height: h)
        f.origin.y = top - h
        if let vf { f = clamp(f, to: vf) }
        panel.setFrame(f, display: true, animate: animate)
        frameChanged()
    }

    func setSize(_ preset: SizePreset) { setSize(width: preset.size.width) }

    func scale(by factor: CGFloat) { setSize(width: panel.frame.width * factor, animate: false) }

    func snap(to corner: Corner, animate: Bool = true) {
        guard let vf = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(frame(for: corner, in: vf), display: true, animate: animate)
        frameChanged()
    }

    private func frame(for corner: Corner, in vf: NSRect) -> NSRect {
        var f = panel.frame
        let m = Self.snapMargin
        switch corner {
        case .topLeft: f.origin = NSPoint(x: vf.minX + m, y: vf.maxY - f.height - m)
        case .topRight: f.origin = NSPoint(x: vf.maxX - f.width - m, y: vf.maxY - f.height - m)
        case .bottomLeft: f.origin = NSPoint(x: vf.minX + m, y: vf.minY + m)
        case .bottomRight: f.origin = NSPoint(x: vf.maxX - f.width - m, y: vf.minY + m)
        }
        return f
    }

    private func clamp(_ r: NSRect, to vf: NSRect) -> NSRect {
        var f = r
        if f.maxX > vf.maxX { f.origin.x = vf.maxX - f.width }
        if f.minX < vf.minX { f.origin.x = vf.minX }
        if f.maxY > vf.maxY { f.origin.y = vf.maxY - f.height }
        if f.minY < vf.minY { f.origin.y = vf.minY }
        return f
    }

    var opacity: CGFloat { panel.alphaValue }

    func setOpacity(_ value: CGFloat) {
        let v = min(max(value, 0.2), 1.0)
        panel.alphaValue = v
        hud.setOpacity(v)
        UserDefaults.standard.set(Double(v), forKey: "opacity")
        onStateChange?()
    }

    func nudgeOpacity(_ delta: CGFloat) {
        setOpacity(((opacity + delta) * 10).rounded() / 10)
    }

    @objc private func frameChanged() {
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "frame")
        panel.invalidateShadow()
    }

    // MARK: Click-through (ghost mode)

    func setClickThrough(_ on: Bool) {
        clickThrough = on
        panel.ignoresMouseEvents = on
        if on {
            hideURLBar()
            hideHUD(animated: false)
        }
        onStateChange?()
    }

    // MARK: Hover HUD & dodge

    @objc private func hoverTick() {
        guard panel.isVisible, !clickThrough else { return }
        let p = NSEvent.mouseLocation
        let inside = panel.frame.insetBy(dx: -2, dy: -2).contains(p)

        // Dodge: slide to the other side of the screen unless Option is held.
        if Settings.dodgeCursor, inside, !urlBarVisible, NSEvent.pressedMouseButtons == 0,
           !NSEvent.modifierFlags.contains(.option), Date().timeIntervalSince(lastDodge) > 0.5 {
            dodge()
            lastMouse = p
            return
        }

        if inside && p != lastMouse {
            lastActivity = Date()
            if !hudVisible { showHUD() }
        }
        lastMouse = p

        guard hudVisible, !urlBarVisible, NSEvent.pressedMouseButtons == 0 else { return }
        let idle = Date().timeIntervalSince(lastActivity)
        if idle > Self.hideDelay || (!inside && idle > 0.3) {
            hideHUD(animated: true)
        }
    }

    private func dodge() {
        guard let vf = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        lastDodge = Date()
        var f = panel.frame
        let mirroredX = vf.maxX - (f.minX - vf.minX) - f.width
        // If mirroring barely moves it (window near the middle), jump vertically instead.
        if abs(mirroredX - f.minX) < f.width * 0.6 {
            f.origin.y = vf.maxY - (f.minY - vf.minY) - f.height
        } else {
            f.origin.x = mirroredX
        }
        if hudVisible { hideHUD(animated: false) }
        panel.setFrame(clamp(f, to: vf), display: true, animate: true)
        frameChanged()
    }

    private func showHUD() {
        hudVisible = true
        hud.isHidden = false
        grip.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            hud.animator().alphaValue = 1
            grip.animator().alphaValue = 1
        }
    }

    private func hideHUD(animated: Bool) {
        hudVisible = false
        guard animated else {
            hud.alphaValue = 0
            grip.alphaValue = 0
            hud.isHidden = true
            grip.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            hud.animator().alphaValue = 0
            grip.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.hudVisible else { return }
                self.hud.isHidden = true
                self.grip.isHidden = true
            }
        })
    }

    // MARK: URL bar

    func showURLBar() {
        if clickThrough { setClickThrough(false) }
        show()
        if !hudVisible { showHUD() }
        lastActivity = Date()
        urlBarVisible = true
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        urlBar.field.stringValue = YouTubeParser.parse(clip) != nil ? clip.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        urlBar.field.textColor = .labelColor
        urlBar.isHidden = false
        panel.makeKey()
        panel.makeFirstResponder(urlBar.field)
        urlBar.field.currentEditor()?.selectAll(nil)
    }

    func hideURLBar() {
        urlBarVisible = false
        urlBar.isHidden = true
        if panel.firstResponder is NSTextView { panel.makeFirstResponder(webView) }
        lastActivity = Date()
    }

    private func submitURL(_ text: String) {
        if open(text) {
            hideURLBar()
        } else {
            urlBar.flashError()
            NSSound.beep()
        }
    }

    // MARK: Keyboard (when the panel is focused)

    /// Returns true if the event was consumed.
    func handleKey(_ e: NSEvent) -> Bool {
        guard e.window === panel else { return false }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let chars = (e.charactersIgnoringModifiers ?? "").lowercased()

        // Text editing in the URL field: provide the standard edit shortcuts (there is no Edit menu in an agent app).
        if panel.firstResponder is NSTextView {
            if e.keyCode == 53 { hideURLBar(); return true }
            guard cmd else { return false }
            let sel: Selector?
            switch chars {
            case "v": sel = #selector(NSText.paste(_:))
            case "c": sel = #selector(NSText.copy(_:))
            case "x": sel = #selector(NSText.cut(_:))
            case "a": sel = #selector(NSText.selectAll(_:))
            case "z": sel = Selector(("undo:"))
            default: sel = nil
            }
            if let sel { NSApp.sendAction(sel, to: nil, from: nil); return true }
            if chars == "w" { hideURLBar(); return true }
            return false
        }

        // Esc and Command+W hide (and pause) instead of quitting, so Inset and its hotkeys stay available.
        if e.keyCode == 53 && flags.isDisjoint(with: [.command, .option, .control, .shift]) {
            hide()
            return true
        }
        guard cmd, flags.isDisjoint(with: [.control, .option]) else { return false }

        switch e.keyCode {
        case 126: nudgeOpacity(0.1); return true   // up arrow
        case 125: nudgeOpacity(-0.1); return true  // down arrow
        default: break
        }
        switch chars {
        case "=", "+": scale(by: 1.15)
        case "-", "_": scale(by: 1 / 1.15)
        case "v": loadFromClipboard()
        case "l": showURLBar()
        case "w": hide()
        case "q": NSApp.terminate(nil)
        default: return false
        }
        return true
    }

    // MARK: HUDDelegate

    func hudDidPickSize(_ preset: SizePreset) { setSize(preset) }
    func hudDidChangeOpacity(_ value: CGFloat) { setOpacity(value) }
    func hudDidRequestURL() { urlBarVisible ? hideURLBar() : showURLBar() }
    func hudDidRequestClickThrough() { setClickThrough(true) }
    func hudDidRequestClose() { hide() }

    // MARK: WebKit delegates

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        // Keep the top frame on our wrapper; send "Watch on YouTube" style navigations to the browser.
        if navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url,
           let scheme = url.scheme, scheme == "http" || scheme == "https",
           url.host != "localhost" {
            pause()
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            pause()
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if var m = current {
            if status.time > 0 { m.start = Int(status.time) }
            play(m, recordHistory: false)
        } else {
            showPlaceholder()
        }
    }
}
