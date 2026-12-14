import AVFoundation
import Foundation

/// Essais sans interface :
///   Vigie --selftest [entrée] [secondes] [dossier]     prise manuelle, toutes pistes
///   Vigie --selftest-auto [entrée] [dossier] [ch1,ch2] autorec sur une paire stéréo,
///        déclenchée par deux sinusoïdes injectées dans le moteur
enum SelfTest {
    static func run(_ args: [String], auto: Bool, retro: Bool = false) -> Int32 {
        let devs = Devices.inputs()
        let want = args.first ?? ""
        guard let dev = devs.first(where: { want.isEmpty ? $0.uid == Devices.defaultInputUID() : $0.name.localizedCaseInsensitiveContains(want) })
        else { print("✗ entrée introuvable : \(want)"); return 1 }
        let base = URL(fileURLWithPath: (auto ? args.dropFirst().first : args.dropFirst(2).first) ?? NSTemporaryDirectory() + "vigie-test")
        let secs = Double(args.dropFirst().first ?? "") ?? 3

        let rec = Recorder()
        var events: [RecEvent] = []
        rec.onEvent = { e in
            events.append(e)
            switch e {
            case .started(let i): print("▸ début \(i.stem) \(i.auto ? "(auto)" : "")")
            case .ended(let r): print("■ fin \(r.info.stem) : \(String(format: "%.2f", Double(r.frames) / r.rate)) s, aperçu \(r.overview.count) colonnes, crête \(String(format: "%.1f", Double(r.overview.max() ?? 0) / 255 * 60 - 60)) dB")
                print("  crêtes : " + r.peaks.map { String(format: "%.1f", 20 * log10(max($0, 1e-6))) }.joined(separator: " / ")
                      + " dBFS · saturés : \(r.clips) · instants : \(r.clipTimes.map { String(format: "%.2f", $0) })")
            case .marker(let t): print("◆ repère à \(String(format: "%.2f", t)) s")
            case .error(let m): print("✗ \(m)")
            }
        }
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        do {
            try rec.open(dev.objectID)
            var cfg = RecConfig()
            cfg.base = base
            cfg.session = auto ? "Essai Auto" : "Essai Vigie"
            if retro {
                // 2 s de bruit de fond, une note de 1 s, 3 s de bruit, puis « garder » :
                // attendu ≈ 1 s de pré-roll + 1 s + 3 s, sans le silence du début.
                cfg.groups = [TrackGroup(chans: [0, 1], name: "Rattrapage")]
                cfg.threshold = Float(pow(10, -40.0 / 20))
                cfg.preroll = 1
                cfg.retroMinutes = 0.5
                rec.configure(cfg)
                wait(2)
                rec.injectTone(seconds: 1, amplitude: 0.3)
                wait(3)
                print("mémoire : \(String(format: "%.1f", rec.retroAvailable)) s")
                rec.keepRecent()
                wait(1)
                rec.keepRecent()   // juste après : doit dire qu'il n'y a rien à garder
                wait(0.5)
            } else if auto {
                let pair = (args.dropFirst(2).first ?? "3,4").split(separator: ",").compactMap { Int($0) }.map { $0 - 1 }
                cfg.groups = [TrackGroup(chans: pair, name: "Bouclage")]
                cfg.auto = true
                cfg.threshold = Float(pow(10, -40.0 / 20))
                cfg.stopAfter = 1.5
                cfg.preroll = 1
                rec.configure(cfg)
                wait(1.0)
                // Deux « notes » de 1 s injectées, séparées de 4 s ; le reste
                // du temps, le bruit de fond réel de l'interface (sous le seuil).
                let gain = Float(ProcessInfo.processInfo.environment["VIGIE_TONE_GAIN"] ?? "") ?? 0.3
                for _ in 0..<2 {
                    rec.injectTone(seconds: 1, amplitude: gain)
                    wait(4.5)
                }
            } else {
                cfg.groups = (0..<rec.channels).map { TrackGroup(chans: [$0], name: "Entrée \($0 + 1)") }
                rec.configure(cfg)
                wait(0.3)
                rec.startManual()
                // Deux repères pendant la prise, à 1/3 et 2/3.
                wait(secs / 3); rec.addMarker()
                wait(secs / 3); rec.addMarker()
                wait(secs / 3)
                rec.stopManual()
                wait(0.3)
            }
            if let r = rec.finish() { print("■ fin forcée \(r.info.stem)") }
            print("✓ \(rec.droppedFrames) échantillons perdus")
            rec.close()
            let takes = events.compactMap { if case .ended(let r) = $0 { return r } else { return nil } }
            for t in takes { for f in t.info.files {
                let cues = Wav.readCues(f).map { String(format: "%.2f", $0) }
                print("  \(f.lastPathComponent)\(cues.isEmpty ? "" : "  repères : " + cues.joined(separator: ", "))")
            } }
            return takes.isEmpty ? 1 : 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }

    /// Vigie --selftest-play <fichier.wav> [sortie] : position lue toutes les 0,5 s.
    static func play(_ args: [String]) -> Int32 {
        guard let path = args.first else { print("✗ fichier ?"); return 1 }
        let player = Player()
        if let want = args.dropFirst().first, let d = Devices.outputs().first(where: { $0.name.localizedCaseInsensitiveContains(want) }) {
            player.outputUID = d.uid
            print("sortie : \(d.name)")
        }
        var e = TakeEntry()
        e.files = [path]
        do { try player.load(e) } catch { print("✗ \(error.localizedDescription)"); return 1 }
        print("durée \(String(format: "%.2f", player.duration)) s")
        player.play()
        var last = -1.0
        for _ in 0..<Int(player.duration * 2) + 3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            print(String(format: "  %.2f s %@", player.position, player.playing ? "▶" : "■"))
            if !player.playing { break }
            last = player.position
        }
        let w = WaveCache.load(URL(fileURLWithPath: path)) ?? []
        print("onde : \(w.count) colonnes, crête \(String(format: "%.1f", 20 * log10(Double(w.max() ?? 0)))) dB")
        return last > 0 ? 0 : 1
    }

    /// Vigie --selftest-export <dossier> : exporte la première prise à fiche
    /// trouvée (mixage WAV, mixage M4A entre R1 et R2, pistes entre R1 et R2).
    /// `--selftest-report <dossier>` : prises factices, compte rendu, notes à la main conservées.
    static func report(_ args: [String]) -> Int32 {
        let base = URL(fileURLWithPath: args.first ?? NSTemporaryDirectory() + "vigie-report", isDirectory: true)
        let fm = FileManager.default
        var ok = true
        func check(_ c: Bool, _ what: String) { print((c ? "✓ " : "✗ ") + what); ok = ok && c }
        let cal = Calendar(identifier: .gregorian)
        let d0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18, minute: 55, second: 40))!
        var takes: [TakeEntry] = []
        for (n, (offset, secs, star, note)) in [(0.0, 252.0, true, "Le pont à 2:10, à reprendre"), (900.0, 95.0, false, ""),
                                                 (2400.0, 610.0, false, "Pads trop forts")].enumerated() {
            var e = TakeEntry()
            e.date = d0.addingTimeInterval(offset)
            e.session = "Jam du soir"
            e.stem = Naming.takeBase(session: e.session, date: e.date)
            let dir = Naming.folder(base: base, session: e.session, date: e.date)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            e.labels = ["T01-02 Synthé lead", "T03-04 Pads"]
            e.files = e.labels.map { l in
                let u = dir.appendingPathComponent("\(e.stem)_\(l.replacingOccurrences(of: " ", with: "_", options: [], range: l.range(of: " ")).replacingOccurrences(of: " ", with: "-")).wav")
                fm.createFile(atPath: u.path, contents: Data())
                return u.path
            }
            e.seconds = secs; e.star = star; e.note = note
            e.markers = n == 0 ? [41, 130] : []
            e.peaks = [0.5, n == 2 ? 1.0 : 0.3]
            if n == 2 { e.clipped = [1]; e.clipTimes = [41.2, 41.8, 52.0] }
            e.auto = n == 1
            e.azaSession = 12
            takes.append(e)
        }
        guard let u = JamReport.write(takes, azaTitle: "MFR_1 — MÉMOIRE RÉSIDUELLE") else { print("✗ rien écrit"); return 1 }
        let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        check(u.lastPathComponent == "Jam-du-soir_2026-12-13_compte-rendu.md"
              && u.deletingLastPathComponent().lastPathComponent == "2026-12-13", "nom et dossier : \(u.lastPathComponent)")
        check(text.contains("**3 prises**") && text.contains("★ 1") && text.contains("de 18h55 à"), "résumé")
        check(text.contains("Séance AZA : MFR_1 — MÉMOIRE RÉSIDUELLE (n° 12)") && text.contains("aza: 12"), "lien AZA")
        check(text.contains("## À reprendre") && text.contains("Le pont à 2:10, à reprendre"), "favoris à reprendre")
        check(text.contains("◆1 0:41 · ◆2 2:10"), "repères")
        check(text.contains("**SAT**") && text.contains("⚠ Saturé à 0:41–0:42, 0:52"), "saturation")
        check(text.contains("](Jam-du-soir_2026-12-13_18h55m40_T01-02_Synth%C3%A9-lead.wav)"), "liens vers les WAV")
        check(text.contains(JamReport.notesPlaceholder), "notes vides")
        // Une note ajoutée à la main survit à une régénération.
        let mine = "Super soirée, refaire la séquence du début avec le Wasp."
        try? text.replacingOccurrences(of: JamReport.notesPlaceholder, with: mine).write(to: u, atomically: true, encoding: .utf8)
        takes[1].note = "Nouvelle note"
        JamReport.write(takes, azaTitle: "MFR_1 — MÉMOIRE RÉSIDUELLE")
        let again = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        check(again.contains(mine) && again.contains("> Nouvelle note") && !again.contains(JamReport.notesPlaceholder),
              "notes de jam conservées à la régénération")
        let mod = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? nil
        Thread.sleep(forTimeInterval: 1.1)
        JamReport.write(takes, azaTitle: "MFR_1 — MÉMOIRE RÉSIDUELLE")
        let mod2 = (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? nil
        check(mod != nil && mod == mod2, "rien réécrit si rien n'a changé")
        print("→ \(u.path)")
        return ok ? 0 : 1
    }

    static func export(_ args: [String]) -> Int32 {
        guard let dir = args.first else { print("✗ dossier ?"); return 1 }
        guard let e = Sheets.scan(URL(fileURLWithPath: dir), skip: []).first else { print("✗ aucune fiche"); return 1 }
        print("prise \(e.stem) · \(e.files.count) fichiers · \(String(format: "%.2f", e.seconds)) s · repères \(e.markers)")
        let tracks = e.files.enumerated().map { i, p in MixTrack(url: URL(fileURLWithPath: p), label: e.labels[i]) }
        let b = Exporter.bounds(e)
        let r1 = b.count > 2 ? b[1] : b[0], r2 = b.count > 3 ? b[2] : b[b.count - 1]
        let jobs: [ExportJob] = [
            ExportJob(entry: e, kind: .mix, format: .wav, tracks: tracks, start: 0, end: e.seconds, rangeTag: ""),
            ExportJob(entry: e, kind: .mix, format: .m4a, tracks: tracks.enumerated().map { i, t in
                var t = t; t.pan = i == 0 ? -1 : 0.5; t.gainDB = i == 0 ? 6 : -6; return t },
                      start: r1.t, end: r2.t, rangeTag: "\(r1.tag)-\(r2.tag)", normalize: true),
            ExportJob(entry: e, kind: .stems, format: .wav, tracks: tracks, start: r1.t, end: r2.t, rangeTag: "\(r1.tag)-\(r2.tag)"),
        ]
        for j in jobs {
            do {
                let r = try Exporter.run(j) { _ in }
                for u in r.urls {
                    let f = try AVAudioFile(forReading: u)
                    let peak = WaveCache.load(u, bins: 1)?.first ?? 0
                    print(String(format: "✓ %@ · %.2f s · %d can. · %.0f Hz · crête %.1f dB · atténuation %.1f dB · repères %@",
                                 u.lastPathComponent, Double(f.length) / f.fileFormat.sampleRate, f.fileFormat.channelCount,
                                 f.fileFormat.sampleRate, 20 * log10(max(peak, 1e-9)), r.attenuationDB,
                                 u.pathExtension == "wav" ? "\(Wav.readCues(u).map { String(format: "%.2f", $0) })" : "—"))
                }
            } catch { print("✗ \(j.kind.rawValue) : \(error)"); return 1 }
        }
        return 0
    }
}
