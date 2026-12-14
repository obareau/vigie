import AppKit
import Combine

/// Icône de barre des menus : l'état de Vigie d'un coup d'œil quand la
/// fenêtre est cachée (● REC 01:23, ◉ AUTO, ✓ GARDÉ…), et ses commandes.
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let store: Store
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?
    var showWindow: () -> Void = {}

    init(store: Store) {
        self.store = store
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        Publishers.Merge3(store.$recording.map { _ in () }, store.$auto.map { _ in () }, store.$flash.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &bag)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            if self?.store.recording == true { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    private static let orange = NSColor(red: 0xF9 / 255, green: 0x73 / 255, blue: 0x16 / 255, alpha: 1)

    private func refresh() {
        let text: String
        var hot = false
        if let f = store.flash {
            text = f; hot = true
        } else if store.recording {
            let s = Int(store.live.elapsed)
            text = String(format: "● REC %d:%02d", s / 60, s % 60); hot = true
        } else {
            text = store.auto ? "◉ AUTO" : "◉"
        }
        item.button?.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: hot ? Self.orange : NSColor.labelColor,
        ])
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let info = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)
        menu.addItem(.separator())
        add(menu, store.recording ? "Arrêter la prise" : "Enregistrer", "r", #selector(rec))
        let keep = add(menu, "Garder les \(clock(store.live.retro)) jouées", "g", #selector(keep))
        keep.isEnabled = !store.recording && store.live.retro > 0.5
        let mark = add(menu, "Poser un repère", "e", #selector(marker))
        mark.isEnabled = store.recording || store.player.playing
        let auto = add(menu, "Mode auto", "a", #selector(toggleAuto))
        auto.state = store.auto ? .on : .off
        menu.addItem(.separator())
        let last = add(menu, "Réécouter la dernière prise", "", #selector(playLast))
        last.isEnabled = !store.carnet.isEmpty
        add(menu, "Afficher Vigie", "", #selector(show))
        menu.addItem(.separator())
        add(menu, "Quitter Vigie", "", #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ key: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        if !key.isEmpty { i.keyEquivalentModifierMask = [.command, .option, .control] }
        i.target = self
        menu.addItem(i)
        return i
    }

    private var status: String {
        if store.recording { return "En prise : \(store.current?.stem ?? "")" }
        let dev = store.device?.name ?? "aucune entrée"
        return store.auto ? "En veille sur \(dev), seuil \(Int(store.thresholdDB)) dB" : "Prête sur \(dev)"
    }

    private func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    @objc private func rec() { store.toggle() }
    @objc private func keep() { store.keepRecent() }
    @objc private func marker() { store.addMarker() }
    @objc private func toggleAuto() { store.auto.toggle() }
    @objc private func playLast() { store.playLast() }
    @objc private func show() { showWindow() }
    @objc private func quit() { NSApp.terminate(nil) }
}
