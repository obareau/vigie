import SwiftUI

/// Encre et papier des fiches de session : lisibles en plein jour.
private enum Paper {
    static let sheet = Color(hex: 0xE8E4DC)
    static let ink = Color(hex: 0x14120F)
    static let soft = Color(hex: 0x14120F).opacity(0.66)
    static let line = Color(hex: 0x14120F).opacity(0.18)
}

/// Bouton encré, pour le papier.
private struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.mono(10, .bold)).foregroundColor(configuration.isPressed ? Paper.sheet : Paper.ink)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(configuration.isPressed ? Paper.ink : .clear)
            .overlay(Rectangle().stroke(Paper.ink.opacity(0.55), lineWidth: 1))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Rectangle())
    }
}

// MARK: - Le dessin d'un disque

/// Un disque dur, capot ouvert. Il se remplit comme un vrai, du bord vers le
/// centre : en gris ce qu'il contient, en orange les prises. La tête est posée
/// là où la prochaine écriture se fera. Le plateau ne tourne que s'il travaille.
struct DriveArt: View, Equatable {
    var used: Double            // 0…1
    var takes: Double           // 0…1, part des prises (comprise dans `used`)
    var present = true
    var work = false            // disque de travail
    var angle = 0.0

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height
            let shell = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1), cornerRadius: H * 0.07)
            guard present else {
                ctx.stroke(shell, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                let R = H * 0.40, c = CGPoint(x: H * 0.5, y: H * 0.5)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)), with: .color(Theme.dim),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                return
            }
            ctx.fill(shell, with: .linearGradient(Gradient(colors: [Color(hex: 0x35322F), Color(hex: 0x1E1C1B)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: H)))
            ctx.stroke(shell, with: .color(work ? Theme.accent : .white.opacity(0.22)), lineWidth: work ? 2 : 1)
            for p in [CGPoint(x: 8, y: 8), CGPoint(x: W - 8, y: 8), CGPoint(x: 8, y: H - 8), CGPoint(x: W - 8, y: H - 8)] {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.black.opacity(0.7)))
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white.opacity(0.25)), lineWidth: 0.7)
            }

            let c = CGPoint(x: H * 0.5, y: H * 0.5), R = H * 0.42, r0 = H * 0.13
            func ring(_ a: Double, _ b: Double) -> Path {      // entre deux rayons
                var p = Path(ellipseIn: CGRect(x: c.x - a, y: c.y - a, width: 2 * a, height: 2 * a))
                p.addPath(Path(ellipseIn: CGRect(x: c.x - b, y: c.y - b, width: 2 * b, height: 2 * b)))
                return p
            }
            /// Rayon où s'arrête une part `f` de la surface, en partant du bord.
            func edge(_ f: Double) -> Double { (R * R - max(0, min(1, f)) * (R * R - r0 * r0)).squareRoot() }
            let eo = FillStyle(eoFill: true)
            ctx.fill(ring(R + 3, 0), with: .color(.black.opacity(0.55)))
            ctx.fill(ring(R, r0), with: .color(Color(hex: 0xBDB9B2)), style: eo)
            // Les prises se voient toujours, même si elles ne pèsent presque rien.
            let others = max(0, used - takes), rOthers = edge(others)
            let rTakes = takes > 0 ? max(r0, min(rOthers - 2.5, edge(used))) : rOthers
            ctx.fill(ring(R, rOthers), with: .color(Color(hex: 0x55514C)), style: eo)
            if takes > 0 { ctx.fill(ring(rOthers, rTakes), with: .color(Theme.accent), style: eo) }
            var r = r0 + 4
            while r < R - 1 { ctx.stroke(ring(r, 0), with: .color(.black.opacity(0.10)), lineWidth: 0.6); r += 4 }
            // Reflets : ils tournent avec le plateau.
            for k in 0..<2 {
                let a = Angle(degrees: angle + Double(k) * 180 - 50)
                var w = Path()
                w.move(to: c); w.addArc(center: c, radius: R, startAngle: a, endAngle: a + .degrees(26), clockwise: false); w.closeSubpath()
                ctx.fill(w, with: .color(.white.opacity(0.20)))
            }
            ctx.fill(ring(r0, 0), with: .color(Color(hex: 0x8D8983)))
            ctx.fill(ring(r0 * 0.45, 0), with: .color(Color(hex: 0x2A2826)))
            for k in 0..<3 {
                let a = (angle + Double(k) * 120) * .pi / 180
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * r0 * 0.72 - 1.6, y: c.y + sin(a) * r0 * 0.72 - 1.6, width: 3.2, height: 3.2)), with: .color(Theme.bg))
            }

            // Le bras : son pivot est à droite, sa tête à la limite de ce qui est écrit.
            let pivot = CGPoint(x: W - H * 0.17, y: H * 0.80)
            let d = hypot(pivot.x - c.x, pivot.y - c.y), arm = d * 0.93
            let base = atan2(c.y - pivot.y, c.x - pivot.x)
            let cosine = (d * d + arm * arm - rTakes * rTakes) / (2 * d * arm)
            let a = base + acos(max(-1, min(1, cosine)))
            let head = CGPoint(x: pivot.x + cos(a) * arm, y: pivot.y + sin(a) * arm)
            var beam = Path(); beam.move(to: pivot); beam.addLine(to: head)
            ctx.stroke(beam, with: .color(.black.opacity(0.4)), style: StrokeStyle(lineWidth: H * 0.055, lineCap: .round))
            ctx.stroke(beam, with: .color(Color(hex: 0xD8D4CC)), style: StrokeStyle(lineWidth: H * 0.035, lineCap: .round))
            ctx.fill(Path(CGRect(x: head.x - 3, y: head.y - 3, width: 6, height: 6)), with: .color(Theme.bg))
            let pr = H * 0.085
            ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - pr, y: pivot.y - pr, width: 2 * pr, height: 2 * pr)), with: .color(Color(hex: 0x8D8983)))
            ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - pr * 0.4, y: pivot.y - pr * 0.4, width: pr * 0.8, height: pr * 0.8)), with: .color(Color(hex: 0x2A2826)))
            // Témoin : allumé sur le disque de travail.
            let led = CGRect(x: W - 24, y: 16, width: 8, height: 8)
            if work { ctx.fill(Path(ellipseIn: led.insetBy(dx: -4, dy: -4)), with: .color(Theme.accent.opacity(0.3))) }
            ctx.fill(Path(ellipseIn: led), with: .color(work ? Theme.accent : .black.opacity(0.6)))
        }
        .accessibilityHidden(true)
    }
}

/// Le même, qui tourne quand il travaille vraiment.
struct SpinningDrive: View {
    let art: DriveArt
    let spinning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !spinning)) { clock in
            // Lue hors du Canvas : sinon l'image resterait figée.
            let a = spinning ? (clock.date.timeIntervalSinceReferenceDate * 300).truncatingRemainder(dividingBy: 360) : 0
            DriveArt(used: art.used, takes: art.takes, present: art.present, work: art.work, angle: a).equatable()
        }
    }
}

// MARK: - En-tête : le disque de travail

struct DiskBox: View {
    @ObservedObject var store: Store

    var body: some View {
        let id = store.workingDisk
        let d = store.disks.first { $0.id == id }
        VStack(alignment: .leading, spacing: 4) {
            Caption(store.moving != nil ? "déplacement \(Int((store.moving?.fraction ?? 0) * 100)) %" : "disque de travail")
            Button { store.showDisks = true } label: {
                HStack(spacing: 7) {
                    SpinningDrive(art: DriveArt(used: d?.used ?? 0, takes: 0, work: true),
                                  spinning: store.recording || store.moving.map { !$0.paused } ?? false)
                        .frame(width: 30, height: 21)
                    Text(d?.name ?? Disks.name(of: id)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text("⇄").foregroundColor(Theme.accent)
                }
                .frame(width: 160, height: 15)
            }
            .buttonStyle(FlatButton())
            .help("Choisir où vont les prises, déplacer ou jeter des sessions (⌘D)\n" + store.activeBase.path)
            .keyboardShortcut("d", modifiers: .command)
        }
    }
}

// MARK: - La fenêtre des disques

private struct DriveFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private enum Ask {
    case move(Lot, Disk)
    case trash(Lot)
}

struct DisksView: View {
    @ObservedObject var store: Store
    @Local private var frames: [String: CGRect] = [:]
    @Local private var held: Lot? = nil          // session tenue par la souris
    @Local private var hand: CGPoint = .zero
    @Local private var open: Set<String> = []
    @Local private var ask: Ask? = nil
    @Local private var query = ""

    private var lots: [Lot] {
        let all = Lot.sessions(store.carnet)
        return query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
    }
    private var over: String? { held == nil ? nil : frames.first { $0.value.contains(hand) }?.key }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(Theme.spaced("disques")).font(Theme.mono(13, .bold)).foregroundColor(Theme.accent)
                Text(held == nil ? "Clique un disque pour y travailler. Glisse une session dessus pour l'y déplacer." : "Lâche sur le disque d'arrivée.")
                    .font(Theme.mono(10)).foregroundColor(Theme.ink.opacity(0.75))
                Spacer()
                Button("AUTRE DOSSIER…") { store.chooseFolder() }
                    .buttonStyle(FlatButton()).disabled(store.recording)
                    .help("Ranger les prises dans un dossier précis. Actuel : " + store.activeBase.path)
                Button("FERMER") { store.showDisks = false }
                    .buttonStyle(FlatButton()).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Rule()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(store.disks) { d in
                        card(d)
                            .background(GeometryReader { g in Color.clear.preference(key: DriveFrames.self, value: [d.id: g.frame(in: .named("disques"))]) })
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onPreferenceChange(DriveFrames.self) { f in frames = f }

            if let m = store.moving { MoveBar(store: store, state: m) }
            if let m = store.message { Banner(text: m, action: "OK") { store.message = nil } }
            sessions
        }
        .frame(width: 1060, height: 720)
        .background(Theme.bg)
        .foregroundColor(Theme.ink)
        .font(Theme.mono())
        .overlay(alignment: .topLeading) {
            if let h = held {
                VStack(alignment: .leading, spacing: 4) {
                    MiniCassette(seed: h.takes[0].stem, star: h.stars > 0).frame(width: 84, height: 54)
                    Text(h.label).font(Theme.mono(10, .bold)).padding(.horizontal, 5).padding(.vertical, 2).background(Theme.bg)
                }
                .shadow(color: .black.opacity(0.6), radius: 8, y: 4)
                .rotationEffect(.degrees(-4))
                .offset(x: hand.x - 30, y: hand.y - 24)
                .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "disques")
        .onAppear { store.refreshDisks(); store.refreshSizes() }
        .confirmationDialog(askTitle, isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } })) {
            switch ask {
            case .move(let lot, let d):
                Button("Déplacer \(plural(store.movable(lot, to: d.id).count, "prise"))") { store.move(lot, to: d) }
            case .trash(let lot):
                Button("Mettre \(plural(store.trashable(lot).count, "prise")) à la corbeille", role: .destructive) { store.trash(lot) }
            case nil: EmptyView()
            }
            Button("Annuler", role: .cancel) {}
        } message: { Text(askText) }
    }

    // MARK: Un disque

    private func takes(on id: String) -> [TakeEntry] { store.carnet.filter { $0.files.first.map { Disks.id(of: $0) == id } ?? false } }

    private func card(_ d: Disk) -> some View {
        let here = takes(on: d.id), bytes = here.reduce(Int64(0)) { $0 + (store.sizes[$1.id] ?? 0) }
        let work = store.workingDisk == d.id
        let busy = store.moving.map { !$0.paused && ($0.target == d.id || $0.sources.contains(d.id)) } ?? false
        let target = over == d.id
        return VStack(alignment: .leading, spacing: 5) {
            SpinningDrive(art: DriveArt(used: d.used, takes: d.total > 0 ? Double(bytes) / Double(d.total) : 0, present: d.present, work: work),
                          spinning: busy || (work && store.recording))
                .frame(width: 190, height: 128)
                .overlay { if target { RoundedRectangle(cornerRadius: 9).stroke(Theme.ink, lineWidth: 3) } }
            HStack(spacing: 6) {
                Text(d.name).font(Theme.mono(12, .bold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(d.kind).font(Theme.mono(8, .bold)).foregroundColor(d.present ? Theme.muted : Theme.accent)
            }
            Text(d.present ? "libre \(Disks.bytes(d.free))" + (store.hours(in: d.free).map { $0 >= 1 ? String(format: " · ≈ %.0f h", $0) : String(format: " · ≈ %.0f min", $0 * 60) } ?? "")
                           : "rebranche-le pour y accéder")
                .foregroundColor(Theme.ink.opacity(0.75))
            Text(here.isEmpty ? "aucune prise" : plural(here.count, "prise") + (d.present ? " · " + Disks.bytes(bytes) : ""))
                .foregroundColor(here.isEmpty ? Theme.muted : Theme.accent)
            if store.backupDisk == d.id {
                Text("+ la COPIE de sauvegarde").foregroundColor(Theme.ink.opacity(0.75))
            }
            if work {
                Text("● LES PRISES VONT ICI").font(Theme.mono(10, .bold)).foregroundColor(Theme.accent).padding(.vertical, 5)
            } else if d.present {
                Button("TRAVAILLER ICI") { store.work(on: d.id) }.buttonStyle(FlatButton()).disabled(store.recording)
            }
        }
        .font(Theme.mono(10))
        .frame(width: 190, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { if d.present, !work { store.work(on: d.id) } }
        .help(d.present ? store.folder(on: d.id).path : "")
    }

    // MARK: Les sessions, sur papier

    private var sessions: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Theme.spaced("sessions")).font(Theme.mono(10, .bold))
                Text(plural(lots.count, "session") + " · " + Disks.bytes(store.sizes.values.reduce(0, +))).font(Theme.mono(10)).foregroundColor(Paper.soft)
                Spacer()
                TextField("Chercher une session…", text: $query)
                    .textFieldStyle(.plain).font(Theme.mono(11)).foregroundColor(Paper.ink)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .overlay(Rectangle().stroke(Paper.ink.opacity(0.4), lineWidth: 1))
                    .frame(width: 210)
            }
            .padding(.horizontal, 18).padding(.vertical, 9)
            Rectangle().fill(Paper.line).frame(height: 1)
            if lots.isEmpty {
                Text(store.carnet.isEmpty ? "Le carnet est vide." : "Aucune session de ce nom.")
                    .font(Theme.mono(11)).foregroundColor(Paper.soft).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lots) { l in
                            row(l)
                            if open.contains(l.id) { ForEach(l.days) { row($0) } }
                        }
                    }
                }
            }
        }
        .foregroundColor(Paper.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Paper.sheet)
        .environment(\.colorScheme, .light)
    }

    private func row(_ l: Lot) -> some View {
        let days = Set(l.takes.map { Naming.day($0.date) }).sorted()
        let present = l.takes.contains { store.absentDisk($0) == nil }
        return HStack(spacing: 12) {
            if l.day == nil {
                Button(open.contains(l.id) ? "▾" : "▸") {
                    if open.contains(l.id) { open.remove(l.id) } else { open.insert(l.id) }
                }
                .buttonStyle(.plain).font(Theme.mono(13, .bold)).frame(width: 16, height: 24)
                .opacity(days.count > 1 ? 1 : 0).disabled(days.count < 2)
                .help("Voir jour par jour")
                MiniCassette(seed: l.takes[0].stem, star: l.stars > 0).equatable().frame(width: 48, height: 31)
            } else {
                Color.clear.frame(width: 76, height: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(l.day == nil ? l.title : Fmt.day.string(from: l.takes[0].date))
                    .font(Theme.mono(l.day == nil ? 12 : 11, l.day == nil ? .bold : .regular)).lineLimit(1)
                Text((l.day == nil ? (days.count > 1 ? "\(days.count) jours, du \(days[0]) au \(days[days.count - 1])" : days[0]) + " · " : "")
                     + plural(l.takes.count, "prise") + " · " + Fmt.dur(l.seconds) + (l.stars > 0 ? " · ★ \(l.stars)" : ""))
                    .font(Theme.mono(10)).foregroundColor(Paper.soft).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(l.disks.map { id in store.disks.first { $0.id == id }?.name ?? Disks.name(of: id) }.joined(separator: " + ")
                 + (present ? "" : " (débranché)"))
                .font(Theme.mono(10, .bold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 210, alignment: .trailing)
            Text(present ? Disks.bytes(l.takes.reduce(0) { $0 + (store.sizes[$1.id] ?? 0) }) : "—").font(Theme.mono(11, .bold)).frame(width: 78, alignment: .trailing)
            Menu {
                ForEach(store.disks.filter { d in d.present && l.disks != [d.id] }) { d in
                    Button("Vers « \(d.name) » (libre \(Disks.bytes(d.free)))") { request(l, d) }
                }
                if !store.disks.contains(where: { d in d.present && l.disks != [d.id] }) { Text("Aucun autre disque branché") }
            }
            label: {
                Text("DÉPLACER ▾").font(Theme.mono(10, .bold)).foregroundColor(Paper.ink)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .overlay(Rectangle().stroke(Paper.ink.opacity(0.55), lineWidth: 1)).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(!present || busy)
            Button("CORBEILLE") { ask = .trash(l) }
                .buttonStyle(InkButton())
                .disabled(!present || busy || store.recording)
        }
        .padding(.horizontal, 18).padding(.vertical, l.day == nil ? 8 : 5)
        .background(held?.id == l.id ? Theme.accent.opacity(0.25) : l.day == nil ? .clear : Paper.ink.opacity(0.05))
        .overlay(alignment: .bottom) { Rectangle().fill(Paper.line).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("disques"))
            .onChanged { v in
                guard present, !busy else { return }
                hand = v.location
                if held == nil { held = l }
            }
            .onEnded { v in
                guard held != nil else { return }
                hand = v.location
                let to = over
                held = nil
                if let to, let d = store.disks.first(where: { $0.id == to }) { request(l, d) }
            })
    }

    private var busy: Bool { store.moving != nil || store.trashing || store.archiving != nil }

    private func request(_ l: Lot, _ d: Disk) {
        if let r = store.refusal(l, to: d) { store.message = r } else { ask = .move(l, d) }
    }

    // MARK: Confirmations

    private var askTitle: String {
        switch ask {
        case .move(let l, let d): return "Déplacer « \(l.label) » vers « \(d.name) » ?"
        case .trash(let l): return "Mettre « \(l.label) » à la corbeille ?"
        case nil: return ""
        }
    }

    private var askText: String {
        switch ask {
        case .move(let l, let d):
            let t = store.movable(l, to: d.id)
            return "\(plural(t.count, "prise")), \(Disks.bytes(store.size(t))), avec leurs exports, notes et compte rendu. Destination : \(store.folder(on: d.id).path).\n"
                + "Chaque fichier est relu et comparé sur « \(d.name) » avant que l'original soit retiré. Pendant une prise, la copie attend."
                + (store.backupDisk == d.id ? "\nAttention : ta COPIE est sur ce même disque. S'il tombe en panne, les deux partent." : "")
        case .trash(let l):
            let t = store.trashable(l), stars = t.filter(\.star).count
            return "\(plural(t.count, "prise")), \(Fmt.dur(t.reduce(0) { $0 + $1.seconds })), \(Disks.bytes(store.size(t)))"
                + (stars > 0 ? ", dont \(plural(stars, "favori")) ★" : "") + ", avec exports, notes et compte rendu.\n"
                + "Tout reste récupérable dans la corbeille du Finder tant que tu ne la vides pas."
                + (store.backupFolder != nil ? " La COPIE garde ce qu'elle a déjà." : "")
                + (t.count < l.takes.count ? "\n\(plural(l.takes.count - t.count, "prise")) sur un disque débranché : pas concernées." : "")
        case nil: return ""
        }
    }
}

/// La bande qui avance d'un disque à l'autre.
private struct MoveBar: View {
    @ObservedObject var store: Store
    let state: MoveState

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title + "  →  " + (store.disks.first { $0.id == state.target }?.name ?? "")).font(Theme.mono(11, .bold)).lineLimit(1)
                Text(state.stopping ? "Arrêt…" : state.paused ? "EN PAUSE : une prise est en cours"
                     : "\(state.done) / \(state.total) prises" + (state.left.map { " · reste ≈ " + Fmt.dur($0.rounded(.up)) } ?? ""))
                    .font(Theme.mono(10)).foregroundColor(state.paused ? Theme.accent : Theme.ink.opacity(0.75))
            }
            .frame(width: 330, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Color(hex: 0x4A3226).opacity(0.45)
                    Theme.accent.frame(width: g.size.width * state.fraction)
                    Rectangle().fill(Theme.ink).frame(width: 2).offset(x: max(0, g.size.width * state.fraction - 1))
                }
            }
            .frame(height: 14)
            Text("\(Int(state.fraction * 100)) %").font(Theme.mono(13, .bold)).frame(width: 52, alignment: .trailing)
            Button("ARRÊTER") { store.stopMove() }.buttonStyle(FlatButton()).disabled(state.stopping)
                .help("La prise en cours de copie reste où elle est ; celles déjà arrivées y restent.")
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rule() }
    }
}
