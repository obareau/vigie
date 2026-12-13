import SwiftUI

// MARK: - Barre d'enregistrement : bouton, horloge, autorec

struct RecBar: View {
    @ObservedObject var store: Store
    @ObservedObject var live: Live

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Button { store.toggle() } label: {
                ZStack {
                    Circle().stroke(store.recording ? Theme.accent : Theme.dim, lineWidth: 2).frame(width: 58, height: 58)
                    if store.recording {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.accent).frame(width: 20, height: 20)
                    } else {
                        Circle().fill(Theme.accent).frame(width: 40, height: 40)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r", modifiers: .command)
            .help(store.recording ? "Arrêter (⌘R, ou ⌃⌥⌘R de n'importe où)" : "Enregistrer (⌘R, ou ⌃⌥⌘R de n'importe où)")

            // Rattrapage : écrire ce qui vient d'être joué hors prise.
            Button { store.keepRecent() } label: {
                VStack(spacing: 3) {
                    Text("GARDER").font(Theme.mono(9, .bold))
                    Text(clock(live.retro).dropFirst(3)).font(Theme.mono(14, .bold))
                }
                .foregroundColor(canKeep ? Theme.ink : Theme.dim)
                .frame(width: 74, height: 50)
                .background(Theme.panel)
                .overlay(Rectangle().stroke(canKeep ? Theme.ink.opacity(0.6) : Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .disabled(store.recording)

            // Repère : pendant la prise, ou à l'écoute d'une prise du carnet.
            Button { store.addMarker() } label: {
                VStack(spacing: 3) {
                    Text("◆").font(Theme.mono(14, .bold))
                    Text("REPÈRE").font(Theme.mono(8, .bold))
                }
                .foregroundColor(store.recording ? Theme.accent : Theme.ink)
                .frame(width: 56, height: 50)
                .background(Theme.panel)
                .overlay(Rectangle().stroke(store.recording ? Theme.accent.opacity(0.7) : Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("e", modifiers: .command)
            .help("Poser un repère : pendant une prise, ou à la position de lecture (⌘E, ou ⌃⌥⌘E de n'importe où). Il est écrit dans les WAV.")
            .help("Écrire ce qui a été joué depuis la dernière prise, jusqu'à \(Int(store.retroMinutes)) min, sans le silence du début (⌘K, ou ⌃⌥⌘K de n'importe où)")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text(clock(live.elapsed))
                        .font(Theme.mono(30, .bold))
                        .foregroundColor(store.recording ? (live.saturating.isEmpty ? Theme.accent : Theme.alarm) : Theme.dim)
                    if store.recording {
                        Text(store.current?.auto == true ? "● AUTO" : "● REC")
                            .font(Theme.mono(11, .bold)).foregroundColor(Theme.accent)
                    }
                }
                Text(status)
                    .font(Theme.mono(10, saturating ? .bold : .regular))
                    .foregroundColor(saturating ? Theme.alarm : store.recording ? Theme.ink : (store.auto ? Theme.accent : Theme.muted))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(minWidth: 230, alignment: .leading)

            Spacer(minLength: 10)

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
                    .frame(width: 110)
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

            VStack(alignment: .trailing, spacing: 5) {
                Text("\(store.armedChannels) / \(store.tracks.count) ENTRÉES").font(Theme.mono(11, .bold))
                Text("\(store.sampleRate > 0 ? "\(Int(store.sampleRate / 1000)) kHz" : "—") · 24 bits · WAV")
                    .foregroundColor(Theme.muted)
                Text(diskLine).foregroundColor(Theme.muted)
                Text(String(format: "mémoire %.0f Mo · ⌃⌥⌘ R K E A", store.retroBytes / 1_000_000))
                    .foregroundColor(store.retroBytes > 1_500_000_000 ? Theme.accent : Theme.muted)
                    .help("⌃⌥⌘R enregistrer · ⌃⌥⌘K garder · ⌃⌥⌘E repère · ⌃⌥⌘A mode auto — même quand Vigie est en arrière-plan")
            }
            .font(Theme.mono(10))
            .fixedSize()
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(saturating ? Theme.alarm.opacity(0.18) : store.recording ? Theme.accent.opacity(0.07) : Color.clear)
    }

    private var saturating: Bool { store.recording && !live.saturating.isEmpty }

    private var canKeep: Bool { !store.recording && live.retro > 0.5 }

    private var status: String {
        if saturating { return "⚠ SATURE · " + live.saturating.joined(separator: " · ") }
        if store.recording, let c = store.current { return "\(Naming.time(c.date)) · \(c.files.count) fichier\(c.files.count > 1 ? "s" : "")" + (live.markers.isEmpty ? "" : " · ◆\(live.markers.count)") }
        if store.auto { return "EN VEILLE · seuil \(Int(store.thresholdDB)) dB · pré-roll \(Int(store.preroll)) s" }
        return "MANUEL · ⌘R pour enregistrer"
    }

    private var diskLine: String {
        let gb = Double(store.freeBytes) / 1_000_000_000
        guard let h = store.hoursLeft else { return "disque : ?" }
        return String(format: "libre %.0f Go · ≈ %@", gb, h >= 1 ? String(format: "%.0f h", h) : String(format: "%.0f min", h * 60))
    }

    private func clock(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

// MARK: - Bande d'onde : la prise qui s'écrit, ou les 10 dernières secondes

struct LiveStrip: View {
    @ObservedObject var store: Store
    @ObservedObject var live: Live

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Caption(store.recording ? "en prise" : "écoute 10 s")
                Text(store.recording ? "\(live.wave.count / 20) s écrites" : (store.auto ? "en veille" : "pas de prise"))
                    .font(Theme.mono(9)).foregroundColor(store.recording ? Theme.accent : Theme.dim)
            }
            .fixedSize()
            .frame(width: 110, alignment: .leading)
            WaveCanvas(values: store.recording ? live.wave : live.recent,
                       color: store.recording ? Theme.accent : Theme.ink.opacity(0.45),
                       thresholdDB: store.auto ? store.thresholdDB : nil,
                       markers: store.recording && !live.wave.isEmpty
                           ? live.markers.map { $0 / (Double(live.wave.count) * Recorder.blockSeconds) } : [])
                .frame(height: 56)
                .background(Theme.panel)
                .overlay {
                    if store.recording && !live.saturating.isEmpty {
                        Text("⚠  SATURE  ·  \(live.saturating.joined(separator: " · "))  ·  BAISSE LE GAIN")
                            .font(Theme.mono(15, .bold)).foregroundColor(Theme.bg)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Theme.alarm)
                            .opacity(Int(live.elapsed * 2) % 2 == 0 ? 1 : 0.75)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(Rectangle().stroke(store.recording && !live.saturating.isEmpty ? Theme.alarm : Color.clear, lineWidth: 2))
                .overlay(Rectangle().stroke(store.recording ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1))
        }
        .padding(.horizontal, 18).padding(.bottom, 12)
        .background(store.recording ? Theme.accent.opacity(0.07) : Color.clear)
    }
}

// MARK: - Pistes

struct TrackList: View {
    @ObservedObject var store: Store
    @ObservedObject var live: Live

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Caption("entrées")
                Spacer()
                Button("TOUT ARMER") { store.setAllArmed(true) }.buttonStyle(FlatButton())
                Button("RIEN") { store.setAllArmed(false) }.buttonStyle(FlatButton())
            }
            .disabled(store.recording)
            .padding(.horizontal, 14).padding(.vertical, 8)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.tracks) { t in
                        TrackRow(store: store, live: live, track: t)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }
}

struct TrackRow: View {
    @ObservedObject var store: Store
    @ObservedObject var live: Live
    let track: Track

    private var index: Int? { store.tracks.firstIndex { $0.id == track.id } }
    private var level: Float { track.id < live.levels.count ? live.levels[track.id] : -120 }
    private var clip: Bool { track.id < live.clips.count && live.clips[track.id] }
    private var partner: Bool { store.isPartner(track) }
    private var lead: Track? { partner ? store.tracks.first { $0.id == track.id - 1 } : nil }
    private var armed: Bool { lead?.armed ?? track.armed }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let i = index, !partner { store.tracks[i].armed.toggle() }
            } label: {
                ZStack {
                    Circle().stroke(armed ? Theme.accent : Theme.dim, lineWidth: 1.5)
                    if armed { Circle().fill(Theme.accent).padding(4) }
                }
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
                .opacity(partner ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            .disabled(store.recording || partner)
            .help(partner ? "Armée avec la piste précédente (paire stéréo)" : (track.armed ? "Piste armée" : "Piste désarmée"))

            Text(String(format: "T%02d", track.id + 1))
                .font(Theme.mono(10, .bold))
                .foregroundColor(armed ? Theme.ink : Theme.dim)
                .frame(width: 26, alignment: .leading)

            if partner {
                Text("↳ droite de \(lead?.name ?? "")")
                    .font(Theme.mono(10)).foregroundColor(Theme.muted)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(width: 130, alignment: .leading)
            } else {
                TextField("Nom", text: Binding(
                    get: { track.name },
                    set: { v in if let i = index { store.tracks[i].name = v } }))
                    .textFieldStyle(.plain)
                    .font(Theme.mono(10))
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(Theme.panel)
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                    .frame(width: 130)
                    .disabled(store.recording)
            }

            // Couplage stéréo : sur les pistes impaires (T01, T03…)
            if track.id % 2 == 0 && track.id + 1 < store.tracks.count {
                Button {
                    if let i = index { store.tracks[i].linked.toggle() }
                } label: {
                    Text("ST").font(Theme.mono(8, .bold))
                        .foregroundColor(track.linked ? Theme.bg : Theme.dim)
                        .frame(width: 20, height: 14)
                        .background(track.linked ? Theme.ink : Color.clear)
                        .overlay(Rectangle().stroke(track.linked ? Theme.ink : Theme.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(store.recording)
                .help(track.linked ? "Paire stéréo : un seul fichier pour T\(track.id + 1) + T\(track.id + 2)" : "Coupler avec la piste suivante en stéréo")
            } else {
                Color.clear.frame(width: 20, height: 14)
            }

            Meter(db: level, dim: !armed, thresholdDB: store.auto ? store.thresholdDB : nil)
                .frame(height: 10)

            Text(level <= -119 ? "  -∞" : String(format: "%5.1f", level))
                .font(Theme.mono(9))
                .foregroundColor(Theme.muted)
                .frame(width: 36, alignment: .trailing)

            Button {
                if track.id < live.clips.count { live.clips[track.id] = false }
            } label: {
                Text("CLIP").font(Theme.mono(8, .bold))
                    .foregroundColor(clip ? Theme.bg : Theme.dim)
                    .padding(.horizontal, 3).padding(.vertical, 2)
                    .background(clip ? Theme.accent : Color.clear)
                    .overlay(Rectangle().stroke(clip ? Theme.accent : Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Saturation détectée — cliquer pour effacer")
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(armed && store.recording ? Theme.accent.opacity(0.05) : Color.clear)
    }
}

/// Vumètre horizontal, échelle −60…0 dBFS, repères à −18, −12 et −6,
/// et le seuil d'autorec en orange.
struct Meter: View {
    let db: Float
    let dim: Bool
    var thresholdDB: Double? = nil

    var body: some View {
        GeometryReader { g in
            let frac = CGFloat(max(0, min(1, (db + 60) / 60)))
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.panel)
                Rectangle()
                    .fill(dim ? Theme.dim : (db > -6 ? Theme.accent : Theme.ink.opacity(0.75)))
                    .frame(width: g.size.width * frac)
                ForEach([-18, -12, -6], id: \.self) { m in
                    Rectangle().fill(Theme.bg.opacity(0.9)).frame(width: 1)
                        .offset(x: g.size.width * CGFloat(m + 60) / 60)
                }
                if let t = thresholdDB {
                    Rectangle().fill(Theme.accent).frame(width: 2)
                        .offset(x: g.size.width * CGFloat(t + 60) / 60 - 1)
                }
            }
            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
    }
}
