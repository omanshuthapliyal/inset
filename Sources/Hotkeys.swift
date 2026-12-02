import AppKit
import Carbon.HIToolbox

/// System-wide hotkeys via Carbon's RegisterEventHotKey. Unlike an NSEvent global monitor this needs
/// no Accessibility permission, and the key combo is consumed so it never reaches the app underneath.
@MainActor
final class Hotkeys {
    struct Binding {
        let keyCode: Int
        let display: String
        let title: String
        let action: @MainActor () -> Void
    }

    /// Every binding uses Control + Option + Command so it does not collide with editor shortcuts.
    static let modifierDisplay = "\u{2303}\u{2325}\u{2318}"
    private static let carbonModifiers = UInt32(controlKey | optionKey | cmdKey)
    private static let signature: OSType = 0x494E_5354  // 'INST'

    private(set) var bindings: [Binding] = []
    private var refs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?
    private(set) var failed: [String] = []

    nonisolated(unsafe) private static var current: Hotkeys?

    init(bindings: [Binding]) {
        self.bindings = bindings
    }

    var isEnabled: Bool { !refs.isEmpty }

    func enable() {
        guard refs.isEmpty else { return }
        Hotkeys.current = self
        if handlerRef == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var hk = EventHotKeyID()
                let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                            nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                guard err == noErr, hk.signature == Hotkeys.signature else { return OSStatus(eventNotHandledErr) }
                let index = Int(hk.id)
                MainActor.assumeIsolated {
                    guard let hot = Hotkeys.current, hot.bindings.indices.contains(index) else { return }
                    hot.bindings[index].action()
                }
                return noErr
            }, 1, &spec, nil, &handlerRef)
        }
        failed = []
        for (i, b) in bindings.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(i))
            let st = RegisterEventHotKey(UInt32(b.keyCode), Self.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref { refs.append(ref) } else { failed.append(b.display) }
        }
    }

    func disable() {
        for r in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
    }
}
