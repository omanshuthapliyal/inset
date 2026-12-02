import AppKit
import Darwin

/// Request/response messaging between `inset` invocations and the running app, over distributed
/// notifications. Each payload is a JSON string carried as the notification object.
enum IPC {
    static let bundleID = BuildConfig.bundleID
    static let commandName = Notification.Name(BuildConfig.bundleID + ".command")

    /// LaunchServices can briefly report a running app as absent, so fall back to a quick ping.
    static func otherInstanceRunning() -> Bool {
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.processIdentifier != getpid() }) {
            return true
        }
        return send("ping", [], timeout: 0.4)?["ok"] as? Bool == true
    }

    /// Version from the app bundle's Info.plist (Bundle.main is not the app when run through the CLI symlink).
    static var version: String {
        let info = appBundleURL().flatMap { NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist")) }
        return info?["CFBundleShortVersionString"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    /// Resolves the real executable (following the /usr/local/bin symlink) and walks up to the .app bundle.
    static func appBundleURL() -> URL? {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buf = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buf, &size) == 0 else { return nil }
        var path = String(cString: buf)
        if let rp = realpath(buf, nil) {
            path = String(cString: rp)
            free(rp)
        }
        let app = URL(fileURLWithPath: path)
            .deletingLastPathComponent()  // MacOS
            .deletingLastPathComponent()  // Contents
            .deletingLastPathComponent()  // Inset.app
        return app.pathExtension == "app" ? app : nil
    }

    /// Minimal JSON writer: sorted keys, unescaped slashes, and the shortest round-trip form for
    /// numbers (JSONSerialization prints 4.9 as 4.9000000000000004).
    static func encode(_ obj: Any) -> String {
        switch obj {
        case let s as String:
            var out = "\""
            for u in s.unicodeScalars {
                switch u {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                default:
                    if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
                }
            }
            return out + "\""
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            let t = String(cString: n.objCType)
            if t == "d" || t == "f" {
                let d = n.doubleValue
                guard d.isFinite else { return "null" }
                return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : "\(d)"
            }
            return n.stringValue
        case let a as [Any]:
            return "[" + a.map(encode).joined(separator: ",") + "]"
        case let d as [String: Any]:
            return "{" + d.keys.sorted().map { "\(encode($0)):\(encode(d[$0]!))" }.joined(separator: ",") + "}"
        case is NSNull:
            return "null"
        default:
            return "null"
        }
    }

    static func decode(_ s: String) -> [String: Any]? {
        guard let d = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    /// Waits until the app's listener answers a ping (it may still be starting up), then sends the
    /// command exactly once. Pings are harmless to repeat; real commands such as `seek +30` are not.
    static func sendWhenReady(_ cmd: String, _ args: [String], startupTimeout: TimeInterval = 8) -> [String: Any]? {
        let deadline = Date().addingTimeInterval(startupTimeout)
        while send("ping", [], timeout: 0.5)?["ok"] as? Bool != true {
            if Date() > deadline { return nil }
        }
        return send(cmd, args)
    }

    /// Sends a command to the running app and waits for its reply.
    static func send(_ cmd: String, _ args: [String], timeout: TimeInterval = 3) -> [String: Any]? {
        let waiter = ReplyWaiter()
        let replyName = "\(BuildConfig.bundleID).reply.\(UUID().uuidString)"
        let center = DistributedNotificationCenter.default()
        center.addObserver(waiter, selector: #selector(ReplyWaiter.received(_:)), name: .init(replyName), object: nil,
                           suspensionBehavior: .deliverImmediately)
        defer { center.removeObserver(waiter) }

        let payload = encode(["cmd": cmd, "args": args, "reply": replyName])
        center.postNotificationName(commandName, object: payload, userInfo: nil, deliverImmediately: true)

        let deadline = Date().addingTimeInterval(timeout)
        while waiter.result == nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return waiter.result
    }
}

private final class ReplyWaiter: NSObject {
    var result: [String: Any]?
    @objc func received(_ n: Notification) {
        if let s = n.object as? String { result = IPC.decode(s) ?? ["ok": false, "error": "bad reply"] }
    }
}

/// App-side listener.
@MainActor
final class IPCServer: NSObject {
    private let handler: (String, [String]) -> [String: Any]

    init(handler: @escaping (String, [String]) -> [String: Any]) {
        self.handler = handler
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(received(_:)), name: IPC.commandName, object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    @objc private func received(_ n: Notification) {
        guard let s = n.object as? String, let req = IPC.decode(s), let cmd = req["cmd"] as? String else { return }
        let args = req["args"] as? [String] ?? []
        dbg("ipc \(cmd) \(args)")
        let reply = handler(cmd, args)
        if let replyName = req["reply"] as? String {
            DistributedNotificationCenter.default().postNotificationName(
                .init(replyName), object: IPC.encode(reply), userInfo: nil, deliverImmediately: true)
        }
    }
}
