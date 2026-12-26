import Carbon.HIToolbox

/// The system-wide summon shortcut.
@MainActor
final class GlobalHotkey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: () -> Void

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    /// Registers the configured binding. Returns false only when Carbon
    /// rejected the install/register — a disabled or invalid config is a
    /// carried-out "off" state, not a failure.
    func register(_ raw: String) -> Bool {
        switch HotkeyParser.parse(raw) {
        case .disabled:
            return true
        case .invalid(let rawValue):
            fantasmaLog("hotkey config \"\(rawValue)\" is invalid — disabled (expected e.g. cmd+grave)")
            return true
        case .hotkey(let binding):
            var eventTypes = [EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )]
            // The C callback cannot capture; its owner keeps this for the
            // whole process (main() retains it), so an unretained pointer
            // is safe. Carbon dispatches hotkey events on the main thread.
            let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
            let installStatus = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, userData in
                    guard let userData else { return noErr }
                    let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
                    MainActor.assumeIsolated {
                        hotkey.onPress()
                    }
                    return noErr
                },
                eventTypes.count,
                &eventTypes,
                userData,
                &handler
            )
            guard installStatus == noErr else {
                fantasmaLog("hotkey handler install failed: \(installStatus)")
                return false
            }
            var ref: EventHotKeyRef?
            let registerStatus = RegisterEventHotKey(
                binding.keyCode,
                binding.modifiers,
                EventHotKeyID(signature: OSType(0x4648_4B59), id: 1), // 'FHKY'
                GetApplicationEventTarget(),
                0,
                &ref
            )
            guard registerStatus == noErr else {
                fantasmaLog("hotkey register failed: \(registerStatus)")
                // Clean the half-installed handler so the next attempt or
                // rollback starts from a known-empty state.
                unregister()
                return false
            }
            self.ref = ref
            fantasmaLog("hotkey registered")
            return true
        }
    }

    /// Swaps a live binding. Invalid edits are rejected before tearing it down,
    /// and a combo macOS refuses rolls back to the previous one, so a live
    /// hotkey is never left dead. `active` is the binding now in force, which
    /// the config must hold so the next reload compares against it.
    func rebind(from previous: String, to requested: String) -> (active: String, failure: String?) {
        if case .invalid(let rawValue) = HotkeyParser.parse(requested) {
            fantasmaLog("hotkey config \"\(rawValue)\" is invalid; keeping previous binding \"\(previous)\"")
            return (previous, "The hotkey \"\(rawValue)\" is invalid.")
        }
        unregister()
        if register(requested) {
            fantasmaLog("hotkey rebound: \"\(previous)\" → \"\(requested)\"")
            return (requested, nil)
        }
        if case .hotkey = HotkeyParser.parse(previous), register(previous) {
            fantasmaLog("rebind failed; kept previous binding \"\(previous)\"")
            return (previous, "macOS refused the hotkey \"\(requested)\". \"\(previous)\" is still active.")
        }
        fantasmaLog("rebind failed; hotkey disabled")
        return ("", "macOS refused the hotkey \"\(requested)\". No hotkey is active.")
    }

    func unregister() {
        if let ref {
            UnregisterEventHotKey(ref)
            self.ref = nil
        }
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }
}
