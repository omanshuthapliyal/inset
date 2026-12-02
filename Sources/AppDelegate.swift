import AppKit
import Carbon.HIToolbox
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let pending: (String, [String])
    private(set) var player: PlayerController!
    private(set) var autoPause: AutoPause!
    private var nowPlaying: NowPlaying!
    private var hotkeys: Hotkeys!
    private var ipc: IPCServer!
    private var statusItem: NSStatusItem!
    private var keyMonitor: Any?
    private var launched = false
    private var pendingURLs: [URL] = []

    init(command: String, args: [String]) {
        pending = (command, args)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        player = PlayerController()
        autoPause = AutoPause(player: player)
        nowPlaying = NowPlaying(player: player)
        player.onStateChange = { [weak self] in
            self?.refreshStatusIcon()
            self?.nowPlaying.update()
        }
        buildStatusItem()
        buildHotkeys()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors always run on the main thread.
            nonisolated(unsafe) let e = event
            let consumed = MainActor.assumeIsolated { self?.player.handleKey(e) ?? false }
            return consumed ? nil : event
        }

        ipc = IPCServer { [weak self] cmd, args in
            self?.perform(cmd, args) ?? ["ok": false, "error": "not ready"]
        }

        player.showPlaceholder()
        let (cmd, args) = pending
        if cmd != "show" { _ = perform(cmd, args) }
        player.show()

        launched = true
        for u in pendingURLs { handle(u) }
        pendingURLs.removeAll()
    }

    func applicationWillTerminate(_ notification: Notification) { dbg("terminate") }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// inset://play?url=..., inset://pause, inset://seek?to=+30 ...
    func application(_ application: NSApplication, open urls: [URL]) {
        guard launched else { pendingURLs += urls; return }
        for u in urls { handle(u) }
    }

    private func handle(_ url: URL) {
        if let (cmd, args) = Commands.fromURL(url) { _ = perform(cmd, args) }
    }

    // MARK: Hotkeys

    private func buildHotkeys() {
        let p = player!
        typealias B = Hotkeys.Binding
        let m = Hotkeys.modifierDisplay
        hotkeys = Hotkeys(bindings: [
            B(keyCode: kVK_ANSI_P, display: "\(m)P", title: "Play / Pause") { [weak self] in
                self?.autoPause.userTookOver(); p.togglePlay()
            },
            B(keyCode: kVK_RightArrow, display: "\(m)\u{2192}", title: "Forward 10s") { p.seek(by: 10) },
            B(keyCode: kVK_LeftArrow, display: "\(m)\u{2190}", title: "Back 10s") { p.seek(by: -10) },
            B(keyCode: kVK_ANSI_RightBracket, display: "\(m)]", title: "Next") { p.next() },
            B(keyCode: kVK_ANSI_LeftBracket, display: "\(m)[", title: "Previous") { p.previous() },
            B(keyCode: kVK_ANSI_V, display: "\(m)V", title: "Play URL from Clipboard") { p.loadFromClipboard() },
            B(keyCode: kVK_ANSI_A, display: "\(m)A", title: "Queue URL from Clipboard") {
                if let m = YouTubeParser.parse(NSPasteboard.general.string(forType: .string) ?? "") { p.enqueue(m) } else { NSSound.beep() }
            },
            B(keyCode: kVK_ANSI_L, display: "\(m)L", title: "Enter URL") { p.showURLBar() },
            B(keyCode: kVK_ANSI_H, display: "\(m)H", title: "Show / Hide") { p.toggleVisible() },
            B(keyCode: kVK_ANSI_G, display: "\(m)G", title: "Toggle Ghost Mode") { p.setClickThrough(!p.clickThrough) },
            B(keyCode: kVK_UpArrow, display: "\(m)\u{2191}", title: "Opacity +10%") { p.nudgeOpacity(0.1) },
            B(keyCode: kVK_DownArrow, display: "\(m)\u{2193}", title: "Opacity -10%") { p.nudgeOpacity(-0.1) },
            B(keyCode: kVK_ANSI_Equal, display: "\(m)=", title: "Bigger") { p.scale(by: 1.15) },
            B(keyCode: kVK_ANSI_Minus, display: "\(m)-", title: "Smaller") { p.scale(by: 1 / 1.15) },
            B(keyCode: kVK_ANSI_1, display: "\(m)1", title: "Snap Top Left") { p.snap(to: .topLeft) },
            B(keyCode: kVK_ANSI_2, display: "\(m)2", title: "Snap Top Right") { p.snap(to: .topRight) },
            B(keyCode: kVK_ANSI_3, display: "\(m)3", title: "Snap Bottom Left") { p.snap(to: .bottomLeft) },
            B(keyCode: kVK_ANSI_4, display: "\(m)4", title: "Snap Bottom Right") { p.snap(to: .bottomRight) },
            B(keyCode: kVK_ANSI_O, display: "\(m)O", title: "Open in Browser") { p.openInBrowser() },
        ])
        if Settings.globalHotkeys { hotkeys.enable() }
        if !hotkeys.failed.isEmpty {
            NSLog("Inset: could not register hotkeys (in use by another app): %@", hotkeys.failed.joined(separator: " "))
        }
    }

    // MARK: Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        refreshStatusIcon()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    private func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let ghost = player?.clickThrough ?? false
        let img = NSImage(systemSymbolName: ghost ? "pip.exit" : "pip", accessibilityDescription: "Inset")
            ?? NSImage(systemSymbolName: "play.rectangle", accessibilityDescription: "Inset")
        img?.isTemplate = true
        button.image = img
        button.appearsDisabled = !(player?.isShown ?? true)
        button.toolTip = ghost ? "Inset (ghost mode on)" : "Inset"
    }

    /// The menu is rebuilt each time it opens so it always reflects the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = player.status
        let m = Hotkeys.modifierDisplay

        if player.current != nil {
            let title = s.title.isEmpty ? "Loading..." : s.title
            let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            head.isEnabled = false
            if s.duration > 0 {
                head.toolTip = "\(YouTubeParser.formatTime(s.time)) / \(YouTubeParser.formatTime(s.duration))"
            }
            menu.addItem(head)
            menu.addItem(item(s.isPlaying ? "Pause" : "Play", "\(m)P") { [weak self] in
                self?.autoPause.userTookOver(); self?.player.togglePlay()
            })
            menu.addItem(item("Next", "\(m)]", enabled: !player.queue.isEmpty || s.playlistLength > 0) { [weak self] in self?.player.next() })
            menu.addItem(item("Open in Browser at \(YouTubeParser.formatTime(s.time))", "\(m)O") { [weak self] in self?.player.openInBrowser() })
            menu.addItem(.separator())
        }

        menu.addItem(item("Play URL from Clipboard", "\(m)V") { [weak self] in self?.player.loadFromClipboard() })
        menu.addItem(item("Queue URL from Clipboard", "\(m)A") { [weak self] in
            if let media = YouTubeParser.parse(NSPasteboard.general.string(forType: .string) ?? "") { self?.player.enqueue(media) } else { NSSound.beep() }
        })
        menu.addItem(item("Enter URL...", "\(m)L") { [weak self] in self?.player.showURLBar() })

        let queueMenu = NSMenu()
        if player.queue.isEmpty {
            let e = NSMenuItem(title: "Queue is empty", action: nil, keyEquivalent: "")
            e.isEnabled = false
            queueMenu.addItem(e)
        } else {
            for (i, q) in player.queue.enumerated() {
                queueMenu.addItem(item("\(i + 1). \(q.label)") { [weak self] in self?.player.playQueued(at: i) })
            }
            queueMenu.addItem(.separator())
            queueMenu.addItem(item("Clear Queue") { [weak self] in self?.player.clearQueue() })
        }
        menu.addItem(submenu("Queue (\(player.queue.count))", queueMenu))
        menu.addItem(.separator())

        menu.addItem(item(player.isShown ? "Hide Player" : "Show Player", "\(m)H") { [weak self] in self?.player.toggleVisible() })

        let sizeMenu = NSMenu()
        for p in SizePreset.allCases {
            sizeMenu.addItem(item(p.menuTitle) { [weak self] in self?.player.show(); self?.player.setSize(p) })
        }
        menu.addItem(submenu("Size", sizeMenu))

        let snapMenu = NSMenu()
        for (i, c) in Corner.allCases.enumerated() {
            snapMenu.addItem(item(c.title, "\(m)\(i + 1)") { [weak self] in self?.player.show(); self?.player.snap(to: c) })
        }
        menu.addItem(submenu("Snap to Corner", snapMenu))

        let opMenu = NSMenu()
        for v: CGFloat in [1.0, 0.8, 0.5, 0.3] {
            let it = item("\(Int(v * 100))%") { [weak self] in self?.player.setOpacity(v) }
            it.state = abs(player.opacity - v) < 0.01 ? .on : .off
            opMenu.addItem(it)
        }
        menu.addItem(submenu("Opacity", opMenu))

        let ghost = item("Ghost Mode (Click-Through)", "\(m)G") { [weak self] in
            guard let p = self?.player else { return }
            p.setClickThrough(!p.clickThrough)
        }
        ghost.state = player.clickThrough ? .on : .off
        menu.addItem(ghost)
        menu.addItem(.separator())

        let prefs = NSMenu()
        prefs.addItem(toggle("Resume Where I Left Off", Settings.resumePlayback) { Settings.resumePlayback.toggle() })
        prefs.addItem(toggle("Pause During Calls (mic or camera in use)", Settings.pauseDuringCalls) { Settings.pauseDuringCalls.toggle() })
        prefs.addItem(toggle("Pause When Screen Locks", Settings.pauseOnLock) { Settings.pauseOnLock.toggle() })
        prefs.addItem(toggle("Dodge Cursor (hold Option to interact)", Settings.dodgeCursor) { Settings.dodgeCursor.toggle() })
        prefs.addItem(toggle("Global Hotkeys (\(m))", Settings.globalHotkeys) { [weak self] in
            Settings.globalHotkeys.toggle()
            Settings.globalHotkeys ? self?.hotkeys.enable() : self?.hotkeys.disable()
        })
        prefs.addItem(toggle("Open at Login", SMAppService.mainApp.status == .enabled) { Self.toggleLoginItem() })
        prefs.addItem(.separator())
        let keys = NSMenu()
        for b in hotkeys.bindings {
            let it = NSMenuItem(title: "\(b.display)    \(b.title)", action: nil, keyEquivalent: "")
            it.isEnabled = false
            keys.addItem(it)
        }
        prefs.addItem(submenu("Hotkey Reference", keys))
        menu.addItem(submenu("Settings", prefs))

        menu.addItem(.separator())
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let v = NSMenuItem(title: "Inset \(version)", action: nil, keyEquivalent: "")
        v.isEnabled = false
        menu.addItem(v)
        menu.addItem(item("Quit Inset") { NSApp.terminate(nil) })
    }

    private static func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Open at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can add Inset in System Settings > General > Login Items."
            alert.runModal()
        }
    }

    // MARK: Menu helpers (closure-based so the menu can be rebuilt freely)

    private func item(_ title: String, _ hint: String? = nil, enabled: Bool = true,
                      _ action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let it = ClosureMenuItem(title: title, action: action)
        it.isEnabled = enabled
        if let hint { it.toolTip = hint; it.setHint(hint) }
        return it
    }

    private func toggle(_ title: String, _ on: Bool, _ action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let it = item(title, action: action)
        it.state = on ? .on : .off
        return it
    }

    private func item(_ title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        item(title, nil, action)
    }

    private func submenu(_ title: String, _ sub: NSMenu) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.submenu = sub
        return it
    }
}

/// Menu item that runs a closure and can show a right-aligned hotkey hint.
final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, action: @escaping @MainActor () -> Void) {
        handler = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { MainActor.assumeIsolated { handler() } }

    /// Shows the global hotkey as a dimmed suffix (the menu itself has no key equivalents
    /// because they are system-wide hotkeys, not menu shortcuts).
    func setHint(_ hint: String) {
        let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        s.append(NSAttributedString(string: "\t\(hint)", attributes: [
            .font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: 300)]
        s.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: s.length))
        attributedTitle = s
    }
}
