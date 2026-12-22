import SwiftUI

// MARK: - La platine : bobines, bande, vumètre, touches

struct Deck: View {
    @ObservedObject var store: Store
    @ObservedObject var live: Live
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var still

    private var rec: Bool { store.recording }
    private var saturating: Bool { rec && !live.saturating.isEmpty }
    private var time: Double { rec ? live.elapsed : player.position }
    /// Part de la bande déjà passée à droite.
    private var wound: Double {
        if rec { return live.elapsed.truncatingRemainder(dividingBy: DeckMath.reel) / DeckMath.reel }
        return player.duration > 0 ? player.position / player.duration : 0
    }

    private static let R: CGFloat = 74

    var body: some View {
        HStack(spacing: 14) {
            reel(1 - wound)
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    keys
                    clockBlock
                    Spacer(minLength: 8)
                    ForEach(Array(needles.enumerated()), id: \.offset) { _, n in
                        VUMeter(db: n.db, name: n.name, threshold: store.auto && (rec || !player.playing) ? store.thresholdDB : nil,
                                alarm: saturating && live.saturating.contains { $0.hasSuffix(n.name) }).equatable()
                            .frame(width: 172, height: 92)
                    }
                }
                .frame(height: 92)
                tape.frame(height: 56)
            }
            reel(wound)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background { ribbon }
        .background(saturating ? Theme.alarm.opacity(0.18) : rec ? Theme.accent.opacity(0.07) : Color(hex: 0x100F0E))
    }

    private func reel(_ f: Double) -> some View {
        let r = DeckMath.pack(f) * Self.R
        return ZStack {
            Circle().fill(Color(hex: 0x3A281E)).frame(width: 2 * r, height: 2 * r)
            Circle().strokeBorder(Color(hex: 0x6E4A35), lineWidth: 1).frame(width: 2 * r, height: 2 * r)
            Flange(lit: rec || player.playing).equatable()
                .rotationEffect(.degrees(still ? 0 : -(time * 80).truncatingRemainder(dividingBy: 360)))
        }
        .frame(width: 2 * Self.R, height: 2 * Self.R)
        .accessibilityHidden(true)
    }

    /// La bande qui descend de chaque bobine vers la bande imprimée.
    private var ribbon: some View {
        Canvas { ctx, size in
            let y = size.height - 40, c = 18 + Self.R, mid = size.height / 2, edge = 18 + 2 * Self.R + 16
            for (x, end, f) in [(c, edge, 1 - wound), (size.width - c, size.width - edge, wound)] {
                let r = DeckMath.pack(f) * Self.R, side: CGFloat = x < size.width / 2 ? 1 : -1
                var p = Path()
                p.move(to: CGPoint(x: x + side * r * 0.2, y: mid + r * 0.98)); p.addLine(to: CGPoint(x: end, y: y))
                ctx.stroke(p, with: .color(Color(hex: 0x6E4A35)), lineWidth: 2.5)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Touches

    private var canKeep: Bool { !rec && live.retro > 0.5 }

    private var keys: some View {
        HStack(spacing: 8) {
            Button { store.toggle() } label: {
                VStack(spacing: 7) {
                    if rec {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.bg).frame(width: 22, height: 22).frame(height: 26)
                    } else {
                        Circle().fill(Theme.accent).frame(width: 26, height: 26)
                    }
                    Text(rec ? "STOP" : "REC").font(Theme.mono(9, .bold))
                }
                .frame(width: 76, height: 74)
            }
            .buttonStyle(DeckKey(lit: rec))
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel(rec ? "Arrêter" : "Enregistrer")
            .help(rec ? "Arrêter (⌘R, ou ⌃⌥⌘R de n'importe où)" : "Enregistrer (⌘R, ou ⌃⌥⌘R de n'importe où)")

            // Rattrapage : écrire ce qui vient d'être joué hors prise. La jauge dit combien la mémoire en tient.
            Button { store.keepRecent() } label: {
                VStack(spacing: 6) {
                    Text(Self.clock(live.retro).dropFirst(3)).font(Theme.mono(16, .bold))
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.bg)
                        Rectangle().fill(canKeep ? Theme.accent : Theme.dim)
                            .frame(width: 58 * min(1, live.retro / max(1, store.retroMinutes * 60)))
                    }
                    .frame(width: 58, height: 5)
                    Text("GARDER").font(Theme.mono(9, .bold))
                }
                .foregroundColor(canKeep ? Theme.ink : Theme.muted)
                .frame(width: 84, height: 74)
            }
            .buttonStyle(DeckKey())
            .keyboardShortcut("g", modifiers: .command)
            .disabled(rec)
            .help("Écrire ce qui a été joué depuis la dernière prise, jusqu'à \(Int(store.retroMinutes)) min, sans le silence du début (⌘G, ou ⌃⌥⌘G de n'importe où)")

            // Repère : pendant la prise, ou à l'écoute d'une prise du carnet.
            Button { store.addMarker() } label: {
                VStack(spacing: 7) {
                    Text("◆").font(Theme.mono(20, .bold)).foregroundColor(rec ? Theme.accent : Theme.ink).frame(height: 26)
                    Text("REPÈRE").font(Theme.mono(9, .bold))
                }
                .frame(width: 70, height: 74)
            }
            .buttonStyle(DeckKey())
            .keyboardShortcut("e", modifiers: .command)
            .help("Poser un repère : pendant une prise, ou à la position de lecture (⌘E, ou ⌃⌥⌘E de n'importe où). Il est écrit dans les WAV.")
        }
    }

    // MARK: Horloge

    private var clockBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Circle().fill(lamp).frame(width: 9, height: 9).shadow(color: rec ? lamp : .clear, radius: 5)
                Text(mode).font(Theme.mono(10, .bold)).foregroundColor(rec ? lamp : Theme.muted)
            }
            Text(Self.clock(time))
                .font(Theme.mono(40, .bold))
                .foregroundColor(saturating ? Theme.alarm : rec ? Theme.accent : player.playing ? Theme.ink : Theme.dim)
            Text(status)
                .font(Theme.mono(10, saturating ? .bold : .regular))
                .foregroundColor(saturating ? Theme.alarm : rec ? Theme.ink : Theme.muted)
                .lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var lamp: Color {
        if saturating { return Theme.alarm }
        if rec { return Int(live.elapsed * 2) % 2 == 0 || still ? Theme.accent : Theme.accent.opacity(0.35) }
        return store.auto ? Theme.accent.opacity(0.6) : Theme.dim
    }

    private var mode: String {
        if rec { return store.current?.auto == true ? "REC · AUTO" : "REC" }
        if player.playing { return "LECTURE" }
        return store.auto ? "EN VEILLE" : "À L'ARRÊT"
    }

    private var status: String {
        if saturating { return "⚠ SATURE · " + live.saturating.prefix(3).joined(separator: " · ") }
        if rec, let c = store.current {
            return "depuis \(Naming.time(c.date)) · \(c.files.count) fichier\(c.files.count > 1 ? "s" : "")"
                + (live.markers.isEmpty ? "" : " · ◆\(live.markers.count)")
        }
        if store.auto { return "démarre au-dessus de \(Int(store.thresholdDB)) dB" }
        return "⌘R pour enregistrer"
    }

    /// Ce que montrent les aiguilles : la sortie gauche/droite en réécoute ; sinon une
    /// aiguille par piste armée s'il y en a une ou deux, la plus forte au-delà.
    private var needles: [(db: Double, name: String)] {
        if !rec && player.playing { return [(player.levels.0, "gauche"), (player.levels.1, "droite")] }
        func db(_ i: Int?) -> Double { i.map { Double(live.levels[$0]) } ?? -120 }
        let groups = store.groups
        if groups.isEmpty { return [(-120, "aucune entrée armée")] }
        if groups.count == 1, groups[0].chans.count == 2 {
            return zip(groups[0].chans, ["G", "D"]).map { (db(DeckMath.loudest(live.levels, among: [$0])), "\(groups[0].name) \($1)") }
        }
        if groups.count <= 2 { return groups.map { (db(DeckMath.loudest(live.levels, among: $0.chans)), $0.name) } }
        guard let i = DeckMath.loudest(live.levels, among: groups.flatMap(\.chans)), live.levels[i] > -60 else { return [(-120, "silence")] }
        return [(db(i), groups.first { $0.chans.contains(i) }?.name ?? "")]
    }

    // MARK: Bande : la prise qui s'écrit, ou les 10 dernières secondes

    private var tape: some View {
        WaveCanvas(values: rec ? live.wave : live.recent,
                   color: rec ? Theme.accent : Theme.ink.opacity(0.5),
                   thresholdDB: store.auto ? store.thresholdDB : nil,
                   markers: rec && !live.wave.isEmpty
                       ? live.markers.map { $0 / (Double(live.wave.count) * Recorder.blockSeconds) } : [])
            .background(Color(hex: 0x24170F))
            .overlay(alignment: .topLeading) {
                Text(rec ? "EN PRISE · \(live.wave.count / 20) s écrites" : "10 DERNIÈRES SECONDES")
                    .font(Theme.mono(8, .bold)).foregroundColor(rec ? Theme.accent : Theme.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Theme.bg.opacity(0.7))
            }
            .overlay {
                if saturating {
                    Text("⚠  SATURE  ·  \(live.saturating.joined(separator: " · "))  ·  BAISSE LE GAIN")
                        .font(Theme.mono(15, .bold)).foregroundColor(Theme.bg)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Theme.alarm)
                        .opacity(Int(live.elapsed * 2) % 2 == 0 ? 1 : 0.75)
                        .allowsHitTesting(false)
                }
            }
            .overlay(Rectangle().stroke(saturating ? Theme.alarm : Color(hex: 0x6E4A35), lineWidth: saturating ? 2 : 1))
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

/// Touche de magnétophone : épaisse, elle s'enfonce sous le doigt.
struct DeckKey: ButtonStyle {
    var lit = false

    func makeBody(configuration: Configuration) -> some View { Cap(configuration: configuration, lit: lit) }

    private struct Cap: View {
        let configuration: ButtonStyleConfiguration
        let lit: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let down = configuration.isPressed || lit
            configuration.label
                .foregroundColor(lit ? Theme.bg : Theme.ink)
                .background(lit ? Theme.accent : Color(hex: 0x232120))
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(down ? 0 : 0.14)).frame(height: 1) }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .offset(y: down ? 5 : 0)
                .background {
                    RoundedRectangle(cornerRadius: 4).fill(lit ? Color(hex: 0x7A380B) : Color(hex: 0x3A3735)).offset(y: 6)
                }
                .opacity(enabled ? 1 : 0.5)
                .padding(.bottom, 6)
                .contentShape(Rectangle())
        }
    }
}

/// La joue métallique d'une bobine, ajourée.
struct Flange: View, Equatable {
    var lit = false

    var body: some View {
        Canvas { ctx, size in
            let R = size.width / 2, c = CGPoint(x: R, y: R)
            func ring(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
            var plate = ring(R - 1)
            for k in 0..<3 {
                let a = Double(k) * 2 * .pi / 3
                var hole = Path()
                hole.addArc(center: c, radius: R * 0.86, startAngle: .radians(a + 0.22), endAngle: .radians(a + 1.87), clockwise: false)
                hole.addArc(center: c, radius: R * 0.40, startAngle: .radians(a + 1.70), endAngle: .radians(a + 0.39), clockwise: true)
                hole.closeSubpath()
                plate.addPath(hole)
            }
            ctx.fill(plate, with: .linearGradient(Gradient(colors: [Color(white: 0.80), Color(white: 0.48), Color(white: 0.70)]),
                                                  startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)), style: FillStyle(eoFill: true))
            ctx.stroke(ring(R - 1), with: .color(.white.opacity(0.5)), lineWidth: 1)
            ctx.fill(ring(R * 0.24), with: .color(lit ? Theme.accent : Theme.dim))
            ctx.fill(ring(R * 0.10), with: .color(Theme.bg))
            for k in 0..<3 {
                let a = Double(k) * 2 * .pi / 3 + 0.5
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * R * 0.17 - 2, y: c.y + sin(a) * R * 0.17 - 2, width: 4, height: 4)), with: .color(Theme.bg))
            }
        }
    }
}

/// Vumètre à aiguille, en crête (dBFS), pour une piste ou un côté de la
/// lecture. Il bouge à chaque image.
struct VUMeter: View, Equatable {
    let db: Double
    let name: String
    let threshold: Double?
    let alarm: Bool

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height * 1.12), R = size.height * 0.92, half = 0.80
            func angle(_ x: Double) -> Double { -Double.pi / 2 + (x * 2 - 1) * half }
            func at(_ x: Double, _ r: Double) -> CGPoint { CGPoint(x: c.x + r * cos(angle(x)), y: c.y + r * sin(angle(x))) }
            func line(_ x: Double, _ a: Double, _ b: Double, _ color: Color, _ w: Double) {
                var p = Path(); p.move(to: at(x, a)); p.addLine(to: at(x, b))
                ctx.stroke(p, with: .color(color), lineWidth: w)
            }
            func arc(_ a: Double, _ b: Double, _ color: Color, _ w: Double) {
                var p = Path()
                p.addArc(center: c, radius: R, startAngle: .radians(angle(a)), endAngle: .radians(angle(b)), clockwise: false)
                ctx.stroke(p, with: .color(color), lineWidth: w)
            }
            let hot = DeckMath.needle(-6)
            arc(0, hot, Theme.bg, 1.5); arc(hot, 1, Theme.accent, 4)
            for m in [-60, -40, -20, -12, -6, -3, 0] {
                let x = DeckMath.needle(Double(m)), color = m >= -6 ? Color(hex: 0xC2500A) : Theme.bg
                line(x, R, R + 5, color, 1.5)
                ctx.draw(Text("\(abs(m))").font(Theme.mono(8, .bold)).foregroundColor(color), at: at(x, R + 11))
            }
            if let threshold { line(DeckMath.needle(threshold), R - 8, R, Theme.accent, 3) }
            line(DeckMath.needle(db), size.height * 0.2, R + 3, Theme.bg, 2)
            // Cartouche : quelle entrée, à combien.
            let foot = CGRect(x: 0, y: size.height - 19, width: size.width, height: 19)
            ctx.fill(Path(foot), with: .color(Theme.bg))
            var label = ctx
            label.clip(to: Path(CGRect(x: 0, y: foot.minY, width: size.width - 56, height: 19)))
            label.draw(Text(name.uppercased()).font(Theme.mono(9, .bold)).foregroundColor(Theme.ink), at: CGPoint(x: 8, y: foot.midY), anchor: .leading)
            ctx.draw(Text(db <= -119 ? "-∞" : String(format: "%.0f dB", db)).font(Theme.mono(9, .bold)).foregroundColor(db > -6 ? Theme.accent : Theme.muted),
                     at: CGPoint(x: size.width - 8, y: foot.midY), anchor: .trailing)
            ctx.fill(Path(ellipseIn: CGRect(x: size.width - 15, y: 7, width: 8, height: 8)), with: .color(alarm ? Theme.alarm : Theme.bg.opacity(0.2)))
        }
        .background(Color(hex: 0xE8E4DC))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.dim, lineWidth: 2))
        .help("Niveau en crête : tes pistes armées (la plus forte s'il y en a plus de deux), ou le son qui sort en réécoute. Le trait orange est le seuil d'AUTO.")
        .accessibilityElement().accessibilityLabel("Niveau : \(name), \(Int(db)) décibels")
    }
}

// MARK: - Réglages de la platine

struct DeckRail: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            // Autorec façon enregistreur de poche
            VStack(alignment: .leading, spacing: 3) {
                Caption("mode")
                HStack(spacing: 0) {
                    Button("MANUEL") { store.auto = false }.buttonStyle(FlatButton(active: !store.auto))
                    Button("AUTO") { store.auto = true }.buttonStyle(FlatButton(active: store.auto))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Caption("seuil \(Int(store.thresholdDB)) dB")
                Slider(value: $store.thresholdDB, in: -60...(-6), step: 1)
                    .tint(Theme.accent)
                    .frame(width: 130)
                    .disabled(!store.auto)
            }
            .opacity(store.auto ? 1 : 0.4)
            Nudge(label: "arrêt après", value: $store.stopAfter, range: 1...60, step: 1) { "\(Int($0)) s" }
                .opacity(store.auto ? 1 : 0.4)
                .disabled(!store.auto)
            Nudge(label: "pré-roll", value: $store.preroll, range: 0...Recorder.maxPreroll, step: 1) { "\(Int($0)) s" }
            Nudge(label: "mémoire", value: $store.retroMinutes, range: 1...10, step: 1) { "\(Int($0)) min" }
                .disabled(store.recording)
                .help("Durée gardée en mémoire pour le rattrapage. Changer cette valeur vide la mémoire.")
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(store.armedChannels) / \(store.tracks.count) ENTRÉES · \(store.sampleRate > 0 ? "\(Int(store.sampleRate / 1000)) kHz" : "—") · 24 bits · WAV")
                    .font(Theme.mono(10, .bold))
                HStack(spacing: 0) {
                    Text(diskLine + " · ").foregroundColor(Theme.muted)
                    Text(String(format: "mémoire %.0f Mo · ⌃⌥⌘ R G E A", store.retroBytes / 1_000_000))
                        .foregroundColor(store.retroBytes > 1_500_000_000 ? Theme.accent : Theme.muted)
                        .help("⌃⌥⌘R enregistrer · ⌃⌥⌘G garder · ⌃⌥⌘E repère · ⌃⌥⌘A mode auto — même quand Vigie est en arrière-plan")
                }
            }
            .font(Theme.mono(10))
            .fixedSize()
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
    }

    private var diskLine: String {
        let gb = Double(store.freeBytes) / 1_000_000_000
        guard let h = store.hoursLeft else { return "disque : ?" }
        return String(format: "libre %.0f Go · ≈ %@", gb, h >= 1 ? String(format: "%.0f h", h) : String(format: "%.0f min", h * 60))
    }
}
