import AppKit
import SwiftUI

/// Fenêtre d'export d'une prise : mixage stéréo ou pistes séparées, toute la
/// prise ou un passage entre deux repères.
struct ExportSheet: View {
    let entry: TakeEntry
    let player: Player
    let close: () -> Void

    @Local private var kind = ExportKind.mix
    @Local private var format = ExportFormat.wav
    @Local private var tracks: [MixTrack] = []
    @Local private var from = 0
    @Local private var to = 0
    @Local private var normalize = false
    @Local private var progress: Double?
    @Local private var done: ExportResult?
    @Local private var failure: String?

    private var bounds: [(label: String, tag: String, t: Double)] { Exporter.bounds(entry) }
    private var start: Double { bounds[min(from, bounds.count - 1)].t }
    private var end: Double { bounds[min(to, bounds.count - 1)].t }
    private var valid: Bool { end - start > 0.05 && tracks.contains(where: \.on) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("E X P O R T E R").font(Theme.mono(14, .bold)).foregroundColor(Theme.accent)
                Text(entry.stem).font(Theme.mono(10)).foregroundColor(Theme.muted).lineLimit(1).truncationMode(.middle)
            }

            HStack(spacing: 0) {
                ForEach(ExportKind.allCases) { k in
                    Button(k.rawValue) { kind = k; done = nil }.buttonStyle(FlatButton(active: kind == k))
                }
            }

            section("passage") {
                HStack(spacing: 8) {
                    boundPicker("de", $from)
                    Text("→").foregroundColor(Theme.muted)
                    boundPicker("à", $to)
                    Text(end > start ? "durée " + dur(end - start) : "passage vide")
                        .font(Theme.mono(10, .bold))
                        .foregroundColor(end > start ? Theme.ink : Theme.accent)
                    Spacer()
                    if entry.markers.isEmpty {
                        Text("pas de repère : toute la prise").font(Theme.mono(9)).foregroundColor(Theme.muted)
                    }
                }
            }

            section(kind == .mix ? "pistes · niveau · panoramique" : "pistes") {
                VStack(spacing: 3) {
                    ForEach(tracks.indices, id: \.self) { i in trackRow(i) }
                }
            }

            if kind == .mix {
                HStack(spacing: 18) {
                    section("format") {
                        HStack(spacing: 0) {
                            ForEach(ExportFormat.allCases) { f in
                                Button(f.rawValue) { format = f; done = nil }.buttonStyle(FlatButton(active: format == f))
                            }
                        }
                    }
                    section("niveau") {
                        Button(normalize ? "✓ NORMALISER À −1 dB" : "NORMALISER À −1 dB") { normalize.toggle(); done = nil }
                            .buttonStyle(FlatButton(active: normalize))
                            .help("Monte ou baisse tout le mixage pour que sa crête soit à −1 dBFS. Sinon, il n'est baissé que s'il saturerait.")
                    }
                }
            } else {
                Text("Chaque piste est découpée telle quelle, en WAV 24 bits, avec les repères du passage.")
                    .font(Theme.mono(10)).foregroundColor(Theme.muted)
            }

            Rule()
            footer
        }
        .padding(20)
        .frame(width: 640)
        .background(Theme.bg)
        .foregroundColor(Theme.ink)
        .font(Theme.mono())
        .onAppear(perform: setup)
    }

    // MARK: Morceaux

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 10) {
            if let p = progress {
                ProgressView(value: p).tint(Theme.accent).frame(width: 200)
                Text("export…").font(Theme.mono(10)).foregroundColor(Theme.muted)
            } else if let r = done {
                VStack(alignment: .leading, spacing: 2) {
                    Text("✓ " + (r.urls.count == 1 ? r.urls[0].lastPathComponent : "\(r.urls.count) fichiers") + " · " + dur(r.seconds))
                        .font(Theme.mono(10, .bold)).lineLimit(1).truncationMode(.middle)
                    if r.attenuationDB > 0.05 {
                        Text(String(format: "baissé de %.1f dB pour ne pas saturer", r.attenuationDB))
                            .font(Theme.mono(9)).foregroundColor(Theme.accent)
                    }
                }
                if r.urls.count == 1 {
                    Text("⠿ GLISSER").font(Theme.mono(9, .bold)).foregroundColor(Theme.accent)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .overlay(Rectangle().stroke(Theme.accent, lineWidth: 1))
                        .contentShape(Rectangle())
                        .draggableFile(r.urls[0])
                        .help("Glisser le fichier exporté vers une entrée du Journal d'AZA, le Finder ou un DAW")
                }
                Button("FINDER") { NSWorkspace.shared.activateFileViewerSelecting(r.urls) }.buttonStyle(FlatButton())
            } else if let f = failure {
                Text(f).font(Theme.mono(10)).foregroundColor(Theme.accent).lineLimit(2)
            } else {
                Text("dans le dossier « Exports » à côté de la prise").font(Theme.mono(9)).foregroundColor(Theme.muted)
            }
            Spacer()
            Button(done == nil ? "ANNULER" : "FERMER") { close() }
                .buttonStyle(FlatButton())
                .keyboardShortcut(.cancelAction)
                .disabled(progress != nil)
            Button("EXPORTER") { run() }
                .buttonStyle(FlatButton(active: valid && progress == nil))
                .keyboardShortcut(.defaultAction)
                .disabled(!valid || progress != nil)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Caption(title)
            content()
        }
    }

    private func boundPicker(_ label: String, _ sel: Binding<Int>) -> some View {
        Picker(label, selection: Binding(get: { sel.wrappedValue }, set: { sel.wrappedValue = $0; done = nil })) {
            ForEach(bounds.indices, id: \.self) { i in
                Text(bounds[i].label + (i == 0 || i == bounds.count - 1 ? "" : "  " + dur(bounds[i].t))).tag(i)
            }
        }
        .frame(width: 150)
    }

    private func trackRow(_ i: Int) -> some View {
        let t = tracks[i]
        return HStack(spacing: 6) {
            Button(t.on ? "✓" : " ") { tracks[i].on.toggle(); done = nil }
                .buttonStyle(FlatButton(active: t.on))
                .frame(width: 30)
            Text(t.label).font(Theme.mono(10, .bold)).lineLimit(1).truncationMode(.tail)
                .foregroundColor(t.on ? Theme.ink : Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
            if kind == .mix {
                stepper(gainText(t.gainDB),
                        minus: { tracks[i].gainDB = max(-30, tracks[i].gainDB - 1) },
                        plus: { tracks[i].gainDB = min(12, tracks[i].gainDB + 1) },
                        reset: { tracks[i].gainDB = 0 })
                stepper(panText(t.pan),
                        minus: { tracks[i].pan = max(-1, tracks[i].pan - 0.25) },
                        plus: { tracks[i].pan = min(1, tracks[i].pan + 0.25) },
                        reset: { tracks[i].pan = 0 })
            }
        }
        .disabled(progress != nil)
    }

    private func stepper(_ text: String, minus: @escaping () -> Void, plus: @escaping () -> Void, reset: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button("−") { minus(); done = nil }.buttonStyle(FlatButton())
            Button(text) { reset(); done = nil }
                .buttonStyle(.plain)
                .font(Theme.mono(10, .bold))
                .frame(width: 58).padding(.vertical, 5)
                .background(Theme.panel)
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                .help("Cliquer pour revenir au neutre")
            Button("+") { plus(); done = nil }.buttonStyle(FlatButton())
        }
    }

    private func gainText(_ g: Double) -> String { g == 0 ? "0 dB" : String(format: "%+.0f dB", g) }
    private func panText(_ p: Double) -> String {
        p == 0 ? "C" : (p < 0 ? "G \(Int((-p * 100).rounded()))" : "D \(Int((p * 100).rounded()))")
    }
    private func dur(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Actions

    private func setup() {
        guard tracks.isEmpty else { return }
        let loaded = player.takeID == entry.id
        tracks = entry.files.enumerated().map { i, p in
            var t = MixTrack(url: URL(fileURLWithPath: p), label: i < entry.labels.count ? entry.labels[i] : (p as NSString).lastPathComponent)
            if loaded { t.on = player.solo.isEmpty ? !player.muted.contains(i) : player.solo.contains(i) }
            // Une piste mono garde le centre ; une paire stéréo aussi.
            return t
        }
        // Par défaut : du premier au dernier repère s'il y en a deux ou plus,
        // sinon toute la prise.
        from = entry.markers.count >= 2 ? 1 : 0
        to = entry.markers.count >= 2 ? entry.markers.count : bounds.count - 1
    }

    private func run() {
        let tag: String = (from == 0 && to == bounds.count - 1) ? "" : "\(bounds[from].tag)-\(bounds[to].tag)"
        let job = ExportJob(entry: entry, kind: kind, format: kind == .mix ? format : .wav, tracks: tracks,
                            start: start, end: end, rangeTag: tag, normalize: normalize)
        progress = 0
        done = nil
        failure = nil
        let box = progressBox
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try Exporter.run(job) { p in DispatchQueue.main.async { box(p) } }
                DispatchQueue.main.async { progress = nil; done = r }
            } catch {
                DispatchQueue.main.async { progress = nil; failure = "Export impossible : \(error.localizedDescription)" }
            }
        }
    }

    private var progressBox: (Double) -> Void {
        let b = $progress
        return { p in if b.wrappedValue != nil { b.wrappedValue = p } }
    }
}
