import AppKit
import Carbon
import SwiftUI

struct VigieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Vigie", id: "main") {
            ContentView(store: AppDelegate.store)
                .frame(minWidth: 1340, minHeight: 740)
                .preferredColorScheme(.dark)
                .modifier(KeepOpenWindow())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 880)
    }
}

/// Garde le moyen de rouvrir la fenêtre depuis la barre des menus ou le Dock.
private struct KeepOpenWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear {
            AppDelegate.openMain = { openWindow(id: "main") }
            // Aucun champ texte ne garde le clavier au lancement.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if let w = NSApp.keyWindow, w.firstResponder is NSText { w.makeFirstResponder(nil) }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let store = Store()
    static var openMain: (() -> Void)?
    private var menuBar: MenuBar?

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let store = Self.store
        store.launch()

        // Un champ texte ne prend le clavier que si on clique dedans : sinon,
        // ce que tu tapes ne doit pas finir dans le nom de session.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard w.firstResponder is NSText else { return }
                var v = w.contentView?.hitTest(w.contentView?.convert(w.mouseLocationOutsideOfEventStream, from: nil) ?? .zero)
                let clicked = NSEvent.pressedMouseButtons != 0 || NSApp.currentEvent?.type == .leftMouseDown
                while let x = v { if x is NSTextField || x is NSText { if clicked { return } }; v = x.superview }
                w.makeFirstResponder(nil)
            }
        }

        let bar = MenuBar(store: store)
        bar.showWindow = { Self.showMain() }
        menuBar = bar

        // Une démo ne prend pas les raccourcis globaux de la vraie Vigie.
        guard !Settings.isDemo else { return }

        // ⌃⌥⌘R enregistrer/arrêter · ⌃⌥⌘G garder · ⌃⌥⌘E repère · ⌃⌥⌘A mode auto — de n'importe où.
        var taken: [String] = []
        if !HotKeys.register(1, keyCode: kVK_ANSI_R, { store.toggle() }) { taken.append("⌃⌥⌘R") }
        if !HotKeys.register(2, keyCode: kVK_ANSI_G, { store.keepRecent() }) { taken.append("⌃⌥⌘G") }
        if !HotKeys.register(3, keyCode: kVK_ANSI_A, { store.auto.toggle() }) { taken.append("⌃⌥⌘A") }
        if !HotKeys.register(4, keyCode: kVK_ANSI_E, { store.addMarker() }) { taken.append("⌃⌥⌘E") }
        if !taken.isEmpty { store.message = "Raccourci déjà pris par une autre app : \(taken.joined(separator: ", "))" }
    }

    static func showMain() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.canBecomeMain }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            openMain?()
        }
    }

    /// Fermer la fenêtre ne coupe pas la veille : Vigie reste dans la barre des menus.
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Self.showMain() }
        return true
    }

    /// Une prise en cours est toujours fermée proprement avant de quitter.
    func applicationWillTerminate(_ n: Notification) { Self.store.shutdown() }
}
