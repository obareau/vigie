import SwiftUI

struct ContentView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Header(store: store)
            Rule()
            RecBar(store: store, live: store.live)
            LiveStrip(store: store, live: store.live)
            Rule()
            if store.micDenied {
                Banner(text: "Accès au micro refusé : les entrées restent muettes.", action: "Réglages…") { store.openPrivacy() }
            }
            if let m = store.message {
                Banner(text: m, action: "OK") { store.message = nil }
            }
            if store.dropped > 0 {
                Banner(text: "\(store.dropped) échantillons perdus (disque trop lent ?)", action: nil, perform: {})
            }
            HStack(spacing: 0) {
                TrackList(store: store, live: store.live)
                    .frame(width: 500)
                Rectangle().fill(Theme.line).frame(width: 1)
                CarnetView(store: store, player: store.player, waves: store.waves)
            }
        }
        .background(Theme.bg)
        .foregroundColor(Theme.ink)
        .font(Theme.mono())
    }
}

// MARK: - En-tête : session, entrée, sortie, dossier

struct Header: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("V I G I E").font(Theme.mono(16, .bold)).foregroundColor(Theme.accent)
                Caption("carnet de jam")
            }
            .fixedSize()
            .padding(.trailing, 6)

            VStack(alignment: .leading, spacing: 4) {
                Caption("session")
                TextField("Session", text: $store.session)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(13, .bold))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(Theme.panel)
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                    .frame(width: 200)
                    .disabled(store.recording)
            }

            VStack(alignment: .leading, spacing: 4) {
                Caption("entrée")
                Picker("", selection: Binding(get: { store.deviceUID }, set: { store.selectDevice($0) })) {
                    if store.deviceUID.isEmpty { Text("—").tag("") }
                    ForEach(store.devices) { d in Text("\(d.name) · \(d.inputs) in").tag(d.uid) }
                }
                .labelsHidden()
                .frame(width: 220)
                .disabled(store.recording)
            }

            VStack(alignment: .leading, spacing: 4) {
                Caption("écoute")
                Picker("", selection: Binding(get: { store.outputUID }, set: { store.selectOutput($0) })) {
                    Text("Sortie du système").tag("")
                    ForEach(store.outputs) { d in Text(d.name).tag(d.uid) }
                }
                .labelsHidden()
                .frame(width: 200)
            }

            VStack(alignment: .leading, spacing: 4) {
                Caption("dossier")
                Button { store.chooseFolder() } label: {
                    Text(abbreviate(store.baseFolder.path)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 200, alignment: .leading)
                }
                .buttonStyle(FlatButton())
                .disabled(store.recording)
                .help(store.baseFolder.path)
            }
            Spacer()
            Button("OUVRIR") { store.revealFolder() }.buttonStyle(FlatButton())
        }
        .padding(.horizontal, 18).padding(.top, 34).padding(.bottom, 14)
    }

    private func abbreviate(_ p: String) -> String {
        p.hasPrefix(NSHomeDirectory()) ? "~" + p.dropFirst(NSHomeDirectory().count) : p
    }
}

struct Banner: View {
    let text: String
    let action: String?
    let perform: () -> Void

    var body: some View {
        HStack {
            Text(text).font(Theme.mono(11, .bold)).foregroundColor(Theme.bg)
            Spacer()
            if let action { Button(action, action: perform).buttonStyle(FlatButton()) }
        }
        .padding(.horizontal, 18).padding(.vertical, 6)
        .background(Theme.accent)
    }
}
