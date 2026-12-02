import AppKit
import CoreAudio
import CoreMediaIO

/// Pauses playback when the screen locks, the Mac sleeps, or a call starts (another app is using the
/// microphone or camera), and resumes afterwards if it was the one that paused. Reading "is in use"
/// state does not trigger any permission prompt and does not turn on the recording indicator.
@MainActor
final class AutoPause {
    enum Reason: String { case lock, sleep, call }

    private weak var player: PlayerController?
    private var active: Set<Reason> = []
    private var pausedByUs = false
    private var timer: Timer?
    private(set) var callActive = false

    init(player: PlayerController) {
        self.player = player
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(unlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        // A call already in progress when Inset starts is not a call *starting*: record it without
        // pausing, so a video you open during a call plays.
        callActive = Self.callDetected()

        let t = Timer(timeInterval: 2, target: self, selector: #selector(pollCalls), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func locked() { if Settings.pauseOnLock { begin(.lock) } }
    @objc private func unlocked() { end(.lock) }
    @objc private func willSleep() { begin(.sleep) }
    @objc private func didWake() { end(.sleep) }

    @objc private func pollCalls() {
        let inCall = Self.callDetected()
        guard inCall != callActive else { return }
        callActive = inCall
        inCall ? begin(.call) : end(.call)
    }

    private func begin(_ r: Reason) {
        active.insert(r)
        guard let player, player.status.isPlaying else { return }
        player.pause()
        pausedByUs = true
    }

    private func end(_ r: Reason) {
        active.remove(r)
        guard active.isEmpty, pausedByUs else { return }
        pausedByUs = false
        player?.play()
    }

    /// The user pressed play during a call: stop managing until conditions reset.
    func userTookOver() { pausedByUs = false }

    /// Why playback is currently paused by Inset, if it is ("call", "lock", "sleep").
    var pausedReason: String? {
        guard pausedByUs, let r = [Reason.call, .lock, .sleep].first(where: active.contains) else { return nil }
        return r.rawValue
    }

    private static func callDetected() -> Bool {
        Settings.pauseDuringCalls && (microphoneInUseByOthers() || cameraInUse())
    }

    /// System services that listen to the microphone without a call (Siri, Dictation, voice control).
    private static let ignoredAudioProcesses: Set<String> = [
        "corespeechd", "assistantd", "localspeechrecognition", "com.apple.SpeechRecognitionCore.speechrecognitiond",
        "DictationIM", "VoiceControl", "SiriNCService", "heard",
    ]

    private static func processName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "" }
        return URL(fileURLWithPath: String(cString: buf)).lastPathComponent
    }

    // MARK: Device probes

    static func microphoneInUseByOthers() -> Bool {
        let me = getpid()
        if #available(macOS 14.2, *) {
            for obj in objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
                let pid: pid_t = prop(obj, kAudioProcessPropertyPID, pid_t(0))
                let input: UInt32 = prop(obj, kAudioProcessPropertyIsRunningInput, UInt32(0))
                if input != 0 && pid != me && !ignoredAudioProcesses.contains(processName(pid)) { return true }
            }
            return false
        }
        // Older systems: an input-only device that is running somewhere.
        for dev in objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) {
            let hasInput = streamCount(dev, kAudioObjectPropertyScopeInput) > 0
            let hasOutput = streamCount(dev, kAudioObjectPropertyScopeOutput) > 0
            guard hasInput && !hasOutput else { continue }
            let running: UInt32 = prop(dev, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0))
            if running != 0 { return true }
        }
        return false
    }

    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &ids) == noErr else { return false }
        for id in ids {
            var a = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var running: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    private static func address(_ sel: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func objectList(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var a = address(sel)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func prop<T: BinaryInteger>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ def: T) -> T {
        var a = address(sel)
        var v = def
        var size = UInt32(MemoryLayout<T>.size)
        let st = withUnsafeMutableBytes(of: &v) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0.baseAddress!) }
        return st == noErr ? v : def
    }

    private static func streamCount(_ dev: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }
}
