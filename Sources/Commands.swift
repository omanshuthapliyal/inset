import AppKit

/// The single command vocabulary shared by the CLI, the inset:// URL scheme, and the menu.
enum Commands {
    /// Commands that make sense when the app is not running yet (they launch it).
    static let launching: Set<String> = ["play", "open", "add", "show"]

    static let all: Set<String> = [
        "play", "open", "add", "pause", "toggle", "next", "prev", "previous", "seek", "speed", "volume", "vol",
        "mute", "unmute", "size", "opacity", "snap", "ghost", "show", "hide", "status", "queue", "clear",
        "browser", "quit",
    ]

    /// "+30" / "-10" are relative; "90", "1:30", "1m30s" are absolute.
    static func parseSeek(_ s: String) -> (relative: Bool, seconds: Double)? {
        guard let first = s.first else { return nil }
        if first == "+" || first == "-" {
            let rest = String(s.dropFirst())
            guard let v = Double(rest) ?? YouTubeParser.parseTime(rest).map(Double.init) else { return nil }
            return (true, first == "-" ? -v : v)
        }
        guard let v = Double(s) ?? YouTubeParser.parseTime(s).map(Double.init) else { return nil }
        return (false, v)
    }

    /// Converts inset://<command>?url=...&value=... into a command and its arguments.
    static func fromURL(_ url: URL) -> (String, [String])? {
        guard url.scheme == "inset" else { return nil }
        let cmd = (url.host ?? "show").lowercased()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var args: [String] = []
        for key in ["url", "value", "to", "v"] {
            if let v = items.first(where: { $0.name == key })?.value { args.append(v) }
        }
        if items.contains(where: { $0.name == "fromStart" || $0.name == "from-start" }) { args.append("--from-start") }
        return (cmd, args)
    }
}

extension AppDelegate {
    func perform(_ cmd: String, _ rawArgs: [String]) -> [String: Any] {
        let fromStart = rawArgs.contains("--from-start")
        let args = rawArgs.filter { !$0.hasPrefix("--") }
        let arg = args.first ?? ""
        func ok(_ extra: [String: Any] = [:]) -> [String: Any] { ["ok": true].merging(extra) { $1 } }
        func fail(_ msg: String) -> [String: Any] { ["ok": false, "error": msg] }
        func needsPlayer(_ done: Bool) -> [String: Any] { done ? ok() : fail("nothing is playing yet") }

        switch cmd.lowercased() {
        case "play", "open":
            if arg.isEmpty {
                player.show()
                autoPause.userTookOver()
                return needsPlayer(player.play())
            }
            guard player.open(arg, fromStart: fromStart) else { return fail("not a YouTube URL or video ID: \(arg)") }
            return ok()
        case "add":
            guard let m = YouTubeParser.parse(arg) else { return fail("not a YouTube URL or video ID: \(arg)") }
            player.enqueue(m)
            return ok(["queued": player.queue.count])
        case "pause":
            autoPause.userTookOver()
            return needsPlayer(player.pause())
        case "toggle":
            autoPause.userTookOver()
            return needsPlayer(player.togglePlay())
        case "next":
            return player.next() ? ok() : fail("nothing queued")
        case "prev", "previous":
            return needsPlayer(player.previous())
        case "seek":
            guard let s = Commands.parseSeek(arg) else { return fail("usage: seek <+30 | -10 | 90 | 1:30>") }
            return needsPlayer(s.relative ? player.seek(by: s.seconds) : player.seek(to: s.seconds))
        case "speed":
            guard let r = Double(arg.replacingOccurrences(of: "x", with: "")), r > 0 else { return fail("usage: speed <0.25-2>") }
            return needsPlayer(player.setRate(r))
        case "volume", "vol":
            guard let v = Int(arg) else { return fail("usage: volume <0-100>") }
            return needsPlayer(player.setVolume(v))
        case "mute":
            return needsPlayer(player.setMuted(true))
        case "unmute":
            return needsPlayer(player.setMuted(false))
        case "size":
            switch arg.lowercased() {
            case "s", "small": player.setSize(.small)
            case "m", "medium": player.setSize(.medium)
            case "l", "large": player.setSize(.large)
            default:
                guard let w = Double(arg), w > 0 else { return fail("usage: size <s|m|l|width>") }
                player.setSize(width: CGFloat(w))
            }
            player.show()
            return ok()
        case "opacity":
            guard var v = Double(arg.replacingOccurrences(of: "%", with: "")) else { return fail("usage: opacity <20-100 | 0.2-1>") }
            if v > 1 { v /= 100 }
            player.setOpacity(CGFloat(v))
            return ok()
        case "snap":
            guard let c = Corner(rawValue: arg.lowercased()) else { return fail("usage: snap <tl|tr|bl|br>") }
            player.show()
            player.snap(to: c)
            return ok()
        case "ghost":
            switch arg.lowercased() {
            case "on": player.setClickThrough(true)
            case "off": player.setClickThrough(false)
            case "", "toggle": player.setClickThrough(!player.clickThrough)
            default: return fail("usage: ghost [on|off|toggle]")
            }
            return ok(["ghost": player.clickThrough])
        case "show":
            player.show()
            return ok()
        case "hide":
            player.hide()
            return ok()
        case "browser":
            guard player.currentWatchURL != nil else { return fail("nothing is playing yet") }
            player.openInBrowser()
            return ok()
        case "queue":
            return ok(["queue": player.queue.map { $0.watchURL().absoluteString }])
        case "clear":
            player.clearQueue()
            return ok()
        case "status":
            return ok(statusDictionary())
        case "ping":
            return ok()
        case "quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
            return ok()
        default:
            return fail("unknown command: \(cmd)")
        }
    }

    func statusDictionary() -> [String: Any] {
        let s = player.status
        var d: [String: Any] = [
            "running": true,
            "state": player.current == nil ? "idle" : s.stateName,
            "visible": player.isShown,
            "ghost": player.clickThrough,
            "opacity": (Double(player.opacity) * 100).rounded() / 100,
            "size": [Int(player.panel.frame.width), Int(player.panel.frame.height)],
            "queue": player.queue.map { $0.watchURL().absoluteString },
            "callActive": autoPause.callActive,
            "autoPaused": autoPause.pausedReason ?? NSNull(),
        ]
        if let e = player.lastError {
            d["state"] = "error"
            d["error"] = e.message
            d["errorCode"] = e.code
        }
        if player.current != nil {
            d["videoId"] = s.videoID
            d["title"] = s.title
            d["author"] = s.author
            d["position"] = (s.time * 10).rounded() / 10
            d["duration"] = (s.duration * 10).rounded() / 10
            d["rate"] = s.rate
            d["volume"] = s.volume
            d["muted"] = s.muted
            if let u = player.currentWatchURL { d["url"] = u.absoluteString }
            if s.playlistLength > 0 {
                d["playlistIndex"] = s.playlistIndex
                d["playlistLength"] = s.playlistLength
            }
        }
        return d
    }
}
