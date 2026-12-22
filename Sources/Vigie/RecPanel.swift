import SwiftUI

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

            Meter(db: level, dim: !armed, thresholdDB: store.auto ? store.thresholdDB : nil).equatable()
                .frame(height: 11)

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

/// Échelle de LED, −60…0 dBFS par pas de 1,5 dB ; orange au-dessus de −6,
/// et le seuil d'autorec en trait.
struct Meter: View, Equatable {
    let db: Float
    let dim: Bool
    var thresholdDB: Double? = nil

    var body: some View {
        Canvas { ctx, size in
            let n = 40, w = size.width / CGFloat(n)
            for i in 0..<n {
                let at = Float(i) * 1.5 - 60, on = db > at, hot = at >= -6
                let color: Color = on ? (dim ? Theme.dim : hot ? Theme.accent : Theme.ink.opacity(0.85))
                                      : (hot ? Theme.accent.opacity(dim ? 0.08 : 0.2) : Color.white.opacity(dim ? 0.04 : 0.09))
                ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: 0, width: w - 1.5, height: size.height)), with: .color(color))
            }
            if let t = thresholdDB {
                ctx.fill(Path(CGRect(x: size.width * CGFloat(t + 60) / 60 - 1, y: 0, width: 2, height: size.height)), with: .color(Theme.accent))
            }
        }
    }
}
