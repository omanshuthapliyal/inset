import AppKit
import Darwin

func printUsage() {
    print("""
    usage: inset <youtube-url-or-id>          play now (resumes where you left off)
           inset <command> [args] [--json]

    Playback   play [url] [--from-start]  pause  toggle  next  prev
               seek <+30|-10|90|1:30>  speed <0.25-2>  volume <0-100>  mute  unmute
    Queue      add <url>  queue  clear
    Window     show  hide  size <s|m|l|width>  snap <tl|tr|bl|br>
               opacity <20-100>  ghost [on|off|toggle]  browser
    Info       status [--json]  quit

    Accepts watch?v=, youtu.be/, shorts/, embed/, live/ and playlist?list= links or a raw video ID.
    t= / start= timestamps (t=90, t=1m30s) are honored. Commands reach the running instance;
    play/add/show start Inset if needed. Also scriptable via URLs: open "inset://seek?to=+30"

    Global hotkeys (Control+Option+Command): P play/pause, arrows seek/opacity, [ ] prev/next,
    V play clipboard, A queue clipboard, H show/hide, G ghost, 1-4 snap, = - size, O open in browser.

      --foreground   run attached to this terminal (debugging)
      -h, --help     show this help       --version   print version
    """)
}

func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write("inset: \(msg)\n".data(using: .utf8)!)
    exit(code)
}

func printStatus(_ d: [String: Any]) {
    let state = d["state"] as? String ?? "idle"
    guard state != "idle" else {
        print("Inset is running, nothing loaded.")
        return
    }
    let title = (d["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (d["videoId"] as? String ?? "")
    let author = d["author"] as? String ?? ""
    print("\(state.capitalized): \(title)\(author.isEmpty ? "" : "  (\(author))")")
    let pos = YouTubeParser.formatTime(d["position"] as? Double ?? 0)
    let dur = YouTubeParser.formatTime(d["duration"] as? Double ?? 0)
    var line = "  \(pos) / \(dur)   speed \(d["rate"] as? Double ?? 1)x   volume \(d["volume"] as? Int ?? 100)"
    if d["muted"] as? Bool == true { line += " (muted)" }
    print(line)
    if let i = d["playlistIndex"] as? Int, let n = d["playlistLength"] as? Int { print("  playlist \(i + 1) of \(n)") }
    if let e = d["error"] as? String { print("  \(e) (YouTube error \(d["errorCode"] as? Int ?? 0))") }
    if let u = d["url"] as? String { print("  \(u)") }
    let q = d["queue"] as? [String] ?? []
    if !q.isEmpty { print("  queue: \(q.count) up next") }
    if d["ghost"] as? Bool == true { print("  ghost mode on") }
    switch d["autoPaused"] as? String {
    case "call": print("  paused automatically: another app is using the microphone or camera (Settings > Pause During Calls)")
    case "lock": print("  paused automatically while the screen is locked")
    case "sleep": print("  paused automatically for sleep")
    default: break
    }
}

// MARK: Argument parsing

var args = Array(CommandLine.arguments.dropFirst())
// Drop Cocoa / LaunchServices injected arguments (-psn_..., -NSSomeDefault VALUE).
var cleaned: [String] = []
var skipNext = false
for a in args {
    if skipNext { skipNext = false; continue }
    if a.hasPrefix("-psn_") { continue }
    if a.hasPrefix("-NS") || a.hasPrefix("-Apple") { skipNext = true; continue }
    cleaned.append(a)
}
args = cleaned

if args.contains("-h") || args.contains("--help") || args.first == "help" {
    printUsage()
    exit(0)
}
if args.contains("--version") {
    print("\(BuildConfig.cliName) \(IPC.version)")
    exit(0)
}
let foreground = args.contains("--foreground")
let json = args.contains("--json")
args.removeAll { $0 == "--foreground" || $0 == "--json" }

var command = "show"
var commandArgs: [String] = []
if let first = args.first {
    if Commands.all.contains(first.lowercased()) {
        command = first.lowercased()
        commandArgs = Array(args.dropFirst())
    } else if first.hasPrefix("inset://"), let url = URL(string: first), let parsed = Commands.fromURL(url) {
        (command, commandArgs) = parsed
    } else {
        command = "play"
        commandArgs = args
    }
}

// MARK: CLI mode (launched from a shell; parent is not launchd)

if getppid() != 1 && !foreground {
    if ["play", "open", "add"].contains(command), let target = commandArgs.first(where: { !$0.hasPrefix("--") }),
       YouTubeParser.parse(target) == nil {
        fail("not a YouTube URL or video ID: \(target)", code: 2)
    }

    if IPC.otherInstanceRunning() {
        guard let reply = IPC.sendWhenReady(command, commandArgs) else { fail("Inset did not respond") }
        if reply["ok"] as? Bool != true { fail(reply["error"] as? String ?? "command failed") }
        if json {
            var out = reply
            out["ok"] = nil
            print(IPC.encode(out))
        } else if command == "status" {
            printStatus(reply)
        } else if command == "queue" {
            let q = reply["queue"] as? [String] ?? []
            print(q.isEmpty ? "Queue is empty." : q.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        }
        exit(0)
    }

    if command == "status" {
        print(json ? IPC.encode(["running": false]) : "Inset is not running.")
        exit(3)
    }
    guard Commands.launching.contains(command) else { fail("Inset is not running", code: 3) }

    if let app = IPC.appBundleURL() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        let forwarded = command == "show" ? [] : [command] + commandArgs
        p.arguments = ["-a", app.path] + (forwarded.isEmpty ? [] : ["--args"] + forwarded)
        do {
            try p.run()
            p.waitUntilExit()
            exit(p.terminationStatus)
        } catch {
            // Fall through and run in-process.
        }
    }
}

// MARK: App mode

// Second copy launched via Finder/open while one is running: forward and quit.
if IPC.otherInstanceRunning() {
    _ = IPC.send(command, commandArgs, timeout: 1)
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate(command: command, args: commandArgs)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
