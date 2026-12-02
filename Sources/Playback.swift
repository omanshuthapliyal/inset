import Foundation

/// User preferences, backed by UserDefaults.
enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            "resumePlayback": true,
            "pauseDuringCalls": true,
            "pauseOnLock": true,
            "globalHotkeys": true,
            "dodgeCursor": false,
        ])
    }

    static var resumePlayback: Bool { get { d.bool(forKey: "resumePlayback") } set { d.set(newValue, forKey: "resumePlayback") } }
    static var pauseDuringCalls: Bool { get { d.bool(forKey: "pauseDuringCalls") } set { d.set(newValue, forKey: "pauseDuringCalls") } }
    static var pauseOnLock: Bool { get { d.bool(forKey: "pauseOnLock") } set { d.set(newValue, forKey: "pauseOnLock") } }
    static var globalHotkeys: Bool { get { d.bool(forKey: "globalHotkeys") } set { d.set(newValue, forKey: "globalHotkeys") } }
    static var dodgeCursor: Bool { get { d.bool(forKey: "dodgeCursor") } set { d.set(newValue, forKey: "dodgeCursor") } }
}

/// Live state reported by the IFrame API bridge.
struct PlaybackStatus {
    /// YouTube player states: -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering, 5 cued. -2 = no player.
    var state = -2
    var time: Double = 0
    var duration: Double = 0
    var rate: Double = 1
    var volume = 100
    var muted = false
    var videoID = ""
    var title = ""
    var author = ""
    var playlistIndex = -1
    var playlistLength = 0

    var isPlaying: Bool { state == 1 || state == 3 }

    var stateName: String {
        switch state {
        case -1: return "unstarted"
        case 0: return "ended"
        case 1: return "playing"
        case 2: return "paused"
        case 3: return "buffering"
        case 5: return "cued"
        default: return "idle"
        }
    }

    mutating func update(from m: [String: Any]) {
        func num(_ k: String) -> Double? { (m[k] as? NSNumber)?.doubleValue }
        if let v = num("state") { state = Int(v) }
        if let v = num("time") { time = v }
        if let v = num("duration") { duration = v }
        if let v = num("rate") { rate = v }
        if let v = num("volume") { volume = Int(v) }
        if let v = m["muted"] as? Bool { muted = v }
        if let v = m["videoId"] as? String, !v.isEmpty { videoID = v }
        if let v = m["title"] as? String, !v.isEmpty { title = v }
        if let v = m["author"] as? String, !v.isEmpty { author = v }
        if let v = num("playlistIndex") { playlistIndex = Int(v) }
        if let v = num("playlistLength") { playlistLength = Int(v) }
    }
}

/// Remembers where you stopped in each video so it can pick up there next time.
enum ResumeStore {
    private static let key = "resumePositions"
    private static let maxEntries = 300
    private static let minPosition: Double = 15
    private static let endMargin: Double = 20

    static func position(for id: String) -> Int? {
        guard let e = all()[id], let pos = e["p"] else { return nil }
        return pos >= minPosition ? Int(pos) : nil
    }

    static func save(id: String, position: Double, duration: Double) {
        guard !id.isEmpty, position.isFinite else { return }
        var a = all()
        if duration > 0 && position > duration - endMargin {
            a[id] = nil
        } else if position >= minPosition {
            a[id] = ["p": position, "t": Date().timeIntervalSince1970]
        } else {
            return
        }
        if a.count > maxEntries {
            let oldest = a.sorted { ($0.value["t"] ?? 0) < ($1.value["t"] ?? 0) }.prefix(a.count - maxEntries)
            for (k, _) in oldest { a[k] = nil }
        }
        UserDefaults.standard.set(a, forKey: key)
    }

    static func clear(id: String) {
        var a = all()
        a[id] = nil
        UserDefaults.standard.set(a, forKey: key)
    }

    private static func all() -> [String: [String: Double]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]] ?? [:]
    }
}

/// Opt-in troubleshooting log at ~/Library/Logs/Inset-debug.log.
/// Enable with: defaults write <bundle id> debugLog -bool YES
func dbg(_ s: String) {
    guard UserDefaults.standard.bool(forKey: "debugLog") else { return }
    let line = "\(Date().timeIntervalSince1970) \(s)\n"
    let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/Inset-debug.log")
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}
