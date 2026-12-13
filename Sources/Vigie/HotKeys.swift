import Carbon
import Foundation

/// Raccourcis globaux ⌃⌥⌘ + touche, actifs même quand Vigie est derrière les
/// autres apps. API Carbon : aucune autorisation d'accessibilité à demander.
enum HotKeys {
    static let modifiers = UInt32(cmdKey | optionKey | controlKey)
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var refs: [EventHotKeyRef] = []
    private static var installed = false

    /// Renvoie false si la combinaison est déjà prise par une autre app.
    @discardableResult
    static func register(_ id: UInt32, keyCode: Int, _ action: @escaping () -> Void) -> Bool {
        install()
        var ref: EventHotKeyRef?
        let hk = EventHotKeyID(signature: OSType(0x5649_4749), id: id)   // 'VIGI'
        let st = RegisterEventHotKey(UInt32(keyCode), modifiers, hk, GetApplicationEventTarget(), 0, &ref)
        guard st == noErr, let ref else { return false }
        refs.append(ref)
        handlers[id] = action
        return true
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    static func fire(_ id: UInt32) { handlers[id]?() }
}
