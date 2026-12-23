import SwiftUI

struct ContentView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Header(store: store)
            Rule()
            Deck(store: store, live: store.live, player: store.player)
            Rule()
            DeckRail(store: store)
            Rule()
            if store.micDenied {
                Banner(text: "Accès au micro refusé : les entrées restent muettes.", action: "Réglages…") { store.openPrivacy() }
            }
            if store.baseAbsent {
                Banner(text: "Disque de travail « \(Disks.name(of: Disks.id(of: store.baseFolder.path))) » débranché : les prises vont sur ce Mac jusqu'à son retour.",
                       action: "DISQUES") { store.showDisks = true }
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
        // Un panneau plutôt qu'une feuille : ⌘R et ⌘G marchent toujours derrière.
        .overlay {
            if store.showDisks {
                ZStack {
                    Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { store.showDisks = false }
                    DisksView(store: store)
                        .overlay(Rectangle().stroke(Theme.dim, lineWidth: 1))
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.7), radius: 30, y: 10)
                }
            }
        }
        .onAppear { store.refreshDisks() }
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
                HStack(spacing: 6) {
                    Caption("session")
                    if let a = store.aza {
                        Text("AZA #\(a.id)").font(Theme.mono(9, .bold)).foregroundColor(Theme.accent)
                            .help("Liée à la session AZA #\(a.id) : ses prises y apparaîtront")
                    }
                }
                HStack(spacing: 4) {
                    TextField("Session", text: $store.session)
                        .textFieldStyle(.plain)
                        .font(Theme.mono(13, .bold))
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(Theme.panel)
                        .overlay(Rectangle().stroke(store.aza == nil ? Theme.line : Theme.accent, lineWidth: 1))
                        .frame(width: store.azaSessions == nil ? 200 : 150)
                        .disabled(store.recording)
                    if let list = store.azaSessions {
                        AZAMenu(store: store, sessions: list)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Caption("entrée")
                Picker("", selection: Binding(get: { store.deviceUID }, set: { store.selectDevice($0) })) {
                    if store.deviceUID.isEmpty { Text("—").tag("") }
                    ForEach(store.devices) { d in Text("\(d.name) · \(d.inputs) in").tag(d.uid) }
                }
                .labelsHidden()
                .frame(width: 200)
                .disabled(store.recording)
            }

            VStack(alignment: .leading, spacing: 4) {
                Caption("écoute")
                Picker("", selection: Binding(get: { store.outputUID }, set: { store.selectOutput($0) })) {
                    Text("Sortie du système").tag("")
                    ForEach(store.outputs) { d in Text(d.name).tag(d.uid) }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            DiskBox(store: store)

            BackupBox(store: store)
            Spacer()
            Button("OUVRIR") { store.revealFolder() }.buttonStyle(FlatButton())
        }
        .padding(.horizontal, 18).padding(.top, 34).padding(.bottom, 14)
    }

}

/// Choix d'une session AZA récente : son nom de prise devient la session Vigie.
struct AZAMenu: View {
    @ObservedObject var store: Store
    let sessions: [AZASession]

    var body: some View {
        Menu {
            if sessions.isEmpty {
                Text("Aucune session AZA ces 7 derniers jours")
            }
            let today = AZALink.today()
            ForEach(sessions) { s in
                Button((s.date.hasPrefix(today) ? "Aujourd'hui · " : s.date.prefix(10) + " · ") + s.label) {
                    store.linkAZA(s)
                }
            }
        } label: {
            Text("AZA").font(Theme.mono(10, .bold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .disabled(store.recording)
        .help("Prendre le nom de prise d'une session AZA (lecture seule du fichier d'AZA)")
    }
}

func abbreviate(_ p: String) -> String {
    p.hasPrefix(NSHomeDirectory()) ? "~" + p.dropFirst(NSHomeDirectory().count) : p
}

/// Dossier de copie (second disque) et son état.
struct BackupBox: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Caption("copie")
                Text(status.text)
                    .font(Theme.mono(9, .bold))
                    .foregroundColor(status.alert ? Theme.accent : Theme.muted)
                    .lineLimit(1).fixedSize()
            }
            HStack(spacing: 4) {
                Button { store.chooseBackup() } label: {
                    Text(store.backupFolder.map { abbreviate($0.path) } ?? "AUCUNE · CHOISIR")
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 170, alignment: .leading)
                }
                .buttonStyle(FlatButton())
                .help(store.backupFolder?.path ?? "Copier chaque prise sur un second disque")
                if store.backupFolder != nil {
                    Button("×") { store.clearBackup() }
                        .buttonStyle(FlatButton())
                        .help("Ne plus copier (les copies déjà faites restent)")
                }
            }
        }
        .help(status.help)
    }

    private var status: (text: String, alert: Bool, help: String) {
        switch store.backupState {
        case .off:
            return ("", false, "")
        case .ok(let free):
            let go = Double(free) / 1e9
            return ("✓ à jour" + (free > 0 ? String(format: " · %.0f Go", go) : ""), false, "Toutes les prises sont copiées.")
        case .copying(let n):
            return ("copie de \(n) prise\(n > 1 ? "s" : "")…", true, "Copie en cours, en tâche de fond.")
        case .waiting:
            return ("après la prise", false, "La copie reprend à la fin de la prise.")
        case .absent:
            return ("disque absent", true, "Le dossier de copie est introuvable : la copie reprendra quand le disque sera branché.")
        case .failed(let m):
            return ("erreur", true, m)
        }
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
