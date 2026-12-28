import AppKit
import Carbon.HIToolbox

/// A shortcut that works in every app. macOS needs no permission for these.
final class HotKey {
    private static var actions: [UInt32: (_ down: Bool) -> Void] = [:]
    private static var next: UInt32 = 1
    private static let handler: Void = {
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKey.actions[id.id]?(GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, kinds, nil, nil)
    }()

    private var reference: EventHotKeyRef?
    private let id: UInt32
    var works: Bool { reference != nil }

    init(key: Int, modifiers: Int = 0, action: @escaping (_ down: Bool) -> Void) {
        _ = HotKey.handler
        id = HotKey.next
        HotKey.next += 1
        HotKey.actions[id] = action
        RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x4f6e4974, id: id),
                            GetApplicationEventTarget(), 0, &reference)
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        HotKey.actions[id] = nil
    }
}

/// While a request runs: Escape stops it, and moving the mouse hands control back.
@MainActor
final class Watcher {
    var onEscape: () -> Void = {}
    var onMouse: () -> Void = {}
    private var escape: HotKey?
    private var monitors: [Any] = []
    private var ignoreUntil = Date.distantPast

    /// Escape is taken from every other app only while there is something to stop.
    func start(mouse watchMouse: Bool = true) {
        if escape == nil {
            escape = HotKey(key: kVK_Escape) { [weak self] down in
                MainActor.assumeIsolated {
                    guard down, let self, Date() > self.ignoreUntil else { return }
                    self.onEscape()
                }
            }
        }
        mouse(watchMouse)
    }

    func stop() {
        escape = nil
        mouse(false)
    }

    func ignoreEscape(for seconds: TimeInterval) { ignoreUntil = Date().addingTimeInterval(seconds) }

    func mouse(_ on: Bool) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard on else { return }
        // A hand still leaving the mouse after pressing Start isn't a wish to take over.
        let from = Date().addingTimeInterval(0.9)
        var moved = 0.0
        let watch: (NSEvent) -> Void = { [weak self] event in
            // Moves made by a program, such as the driver, name the program that made them.
            guard Date() > from, event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0 == 0 else { return }
            moved += hypot(event.deltaX, event.deltaY)
            if moved > 160 {
                moved = 0
                MainActor.assumeIsolated { self?.onMouse() }
            }
        }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: watch) { monitors.append(monitor) }
    }
}
