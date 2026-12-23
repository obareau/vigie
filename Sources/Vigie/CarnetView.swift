import SwiftUI

enum Fmt {
    static let hour: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "EEEE d MMMM yyyy"; return f
    }()
    static let full: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "EEEE d MMMM yyyy 'à' HH:mm:ss"; return f
    }()
    static let label: DateFormatter = { let f = DateFormatter(); f.dateFormat = "dd.MM.yy HH'h'mm"; return f }()
    static func dur(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Carnet : toutes les prises, par jour

struct CarnetView: View {
    @ObservedObject var store: Store
    @ObservedObject var player: Player
    @ObservedObject var waves: WaveCache
    @Local private var filter = 0          // 0 tout · 1 favoris · 2 session courante
    @Local private var query = ""
    @Local private var toTrash: TakeEntry? = nil

    private var shown: [TakeEntry] {
        store.carnet.filter { e in
            (filter != 1 || e.star) && (filter != 2 || e.session == store.session)
                && (query.isEmpty || e.note.localizedCaseInsensitiveContains(query)
                    || e.stem.localizedCaseInsensitiveContains(query)
                    || e.labels.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
    }

    private var days: [(day: String, items: [TakeEntry])] {
        var out: [(day: String, items: [TakeEntry])] = []
        for e in shown {
            let d = Fmt.day.string(from: e.date)
            if out.last?.day == d { out[out.count - 1].items.append(e) } else { out.append((d, [e])) }
        }
        return out
    }

    @Local private var askArchive = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Caption("carnet")
                Text("\(store.carnet.count) prise\(store.carnet.count > 1 ? "s" : "")").font(Theme.mono(10)).foregroundColor(Theme.muted)
                Spacer()
                HStack(spacing: 0) {
                    Button("TOUT") { filter = 0 }.buttonStyle(FlatButton(active: filter == 0))
                    Button("★") { filter = 1 }.buttonStyle(FlatButton(active: filter == 1))
                    Button("SESSION") { filter = 2 }.buttonStyle(FlatButton(active: filter == 2))
                }
                TextField("Chercher une note…", text: $query)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(10))
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(Theme.panel)
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                    .frame(width: 160)
                if let a = store.archiving {
                    Text(a).font(Theme.mono(10, .bold)).foregroundColor(Theme.accent)
                } else if !store.archiveCandidates.isEmpty {
                    Button("ARCHIVER \(store.archiveCandidates.count)") { askArchive = true }
                        .buttonStyle(FlatButton())
                        .disabled(store.recording)
                        .help("Passer en FLAC (sans perte) les prises de plus de \(Archive.defaultDays) jours, hors favoris")
                }
                Button("SESSIONS") { store.showDisks = true }
                    .buttonStyle(FlatButton())
                    .help("Déplacer des sessions sur un autre disque, ou les jeter (⌘D)")
                Button("▶ DERNIÈRE") { store.playLast() }
                    .buttonStyle(FlatButton())
                    .keyboardShortcut("l", modifiers: .command)
                    .help("Réécouter la dernière prise (⌘L)")
                    .disabled(store.carnet.isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Rule()

            if let e = store.selected {
                TakeDetail(store: store, player: player, waves: waves, entry: e) { toTrash = e }
                Rule()
            }

            if shown.isEmpty {
                VStack(spacing: 6) {
                    if store.carnet.isEmpty {
                        Cassette(title: "PREMIÈRE PRISE", line: "bande vierge", seed: "vierge").frame(width: 230).padding(.bottom, 12)
                            .accessibilityHidden(true)
                    }
                    Text(store.carnet.isEmpty ? "Le carnet est vide." : "Aucune prise ne correspond.")
                    Text(store.carnet.isEmpty ? "⌘R pour enregistrer, AUTO pour laisser Vigie guetter,\n⌘G pour garder ce que tu viens de jouer." : "")
                        .multilineTextAlignment(.center)
                        .foregroundColor(Theme.dim)
                }
                .font(Theme.mono(11))
                .foregroundColor(Theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days, id: \.day) { d in
                            HStack(spacing: 8) {
                                Text(Theme.spaced(d.day))
                                    .font(Theme.mono(9)).foregroundColor(Theme.muted)
                                Spacer()
                                let groups = Array(NSOrderedSet(array: d.items.map(JamReport.group))) as? [JamReport.Group] ?? []
                                ForEach(groups, id: \.self) { g in
                                    Button(groups.count > 1 ? "COMPTE RENDU · \(g.session)" : "COMPTE RENDU") { store.openReport(g) }
                                        .buttonStyle(FlatButton())
                                        .help("Ouvrir le compte rendu de \(g.session) ce jour-là (\(JamReport.fileName(g))), tenu à jour par Vigie. "
                                              + "Ce que tu écris sous « Notes de jam » est conservé.")
                                }
                            }
                            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                            ForEach(d.items) { e in
                                TakeRow(store: store, player: player, entry: e)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
        .confirmationDialog("Archiver en FLAC ?", isPresented: $askArchive) {
            let list = store.archiveCandidates
            Button("Archiver \(list.count) prise\(list.count > 1 ? "s" : "")") { store.archive(list) }
            Button("Annuler", role: .cancel) {}
        } message: {
            let list = store.archiveCandidates
            let bytes = list.flatMap(\.urls).reduce(Int64(0)) { $0 + Archive.size($1) }
            Text("\(list.count) prise\(list.count > 1 ? "s" : "") de plus de \(Archive.defaultDays) jours, hors favoris, soit "
                 + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                 + " de WAV. Le FLAC est sans perte : en général 35 à 70 % de place gagnée. Chaque fichier est vérifié avant que son WAV parte à la corbeille. Live, AZA et le Finder lisent le FLAC ; les repères restent dans le carnet.")
        }
        .confirmationDialog("Mettre cette prise à la corbeille ?",
                            isPresented: Binding(get: { toTrash != nil }, set: { if !$0 { toTrash = nil } }),
                            presenting: toTrash) { e in
            Button("Mettre \(e.files.count) fichier\(e.files.count > 1 ? "s" : "") à la corbeille", role: .destructive) { store.trash(e) }
            Button("Annuler", role: .cancel) {}
        } message: { e in
            Text("\(e.stem)\nLes fichiers restent récupérables dans la corbeille du Finder.")
        }
    }
}

struct TakeRow: View {
    @ObservedObject var store: Store
    @ObservedObject var player: Player
    let entry: TakeEntry

    private var selected: Bool { store.selectedID == entry.id }
    private var playing: Bool { player.takeID == entry.id && player.playing }
    private var missing: Bool { store.missing.contains(entry.id) }

    var body: some View {
        HStack(spacing: 10) {
            Button { store.update(entry.id) { $0.star.toggle() } } label: {
                Text(entry.star ? "★" : "☆").font(Theme.mono(13)).foregroundColor(entry.star ? Theme.accent : Theme.dim)
            }
            .buttonStyle(.plain)
            .help("Favori")

            MiniCassette(seed: entry.stem, star: entry.star).equatable().frame(width: 42, height: 27)
                .opacity(missing ? 0.3 : 1)

            Text(Fmt.hour.string(from: entry.date)).foregroundColor(Theme.muted).frame(width: 62, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.session).font(Theme.mono(10, .bold)).lineLimit(1)
                Text(entry.note.isEmpty ? entry.labels.joined(separator: " · ") : entry.note)
                    .foregroundColor(entry.note.isEmpty ? Theme.dim : Theme.ink.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(width: 170, alignment: .leading)

            WaveCanvas(values: entry.overview.map { Float($0) / 255 }, isLinear: false,
                       color: selected ? Theme.ink : Theme.ink.opacity(0.5), bar: 2,
                       markers: entry.seconds > 0 ? entry.markers.map { $0 / entry.seconds } : [])
                .frame(height: 24)
                .opacity(missing ? 0.3 : 1)

            Text(Fmt.dur(entry.seconds)).frame(width: 52, alignment: .trailing)
            if entry.retro {
                Text("GARDÉ").font(Theme.mono(8, .bold)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 3).overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            }
            if entry.recovered {
                Text("RÉCUP.").font(Theme.mono(8, .bold)).foregroundColor(Theme.accent)
                    .padding(.horizontal, 3).overlay(Rectangle().stroke(Theme.accent, lineWidth: 1))
            }
            if entry.auto {
                Text("AUTO").font(Theme.mono(8, .bold)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 3).overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            }
            if entry.saturated {
                Text("SAT.").font(Theme.mono(8, .bold)).foregroundColor(Theme.bg)
                    .padding(.horizontal, 3).background(Theme.alarm)
                    .help("Saturée : " + entry.clipped.compactMap { $0 < entry.labels.count ? entry.labels[$0] : nil }.joined(separator: ", "))
            }
            if Archive.isArchived(entry) {
                Text("FLAC").font(Theme.mono(8, .bold)).foregroundColor(Theme.muted)
                    .padding(.horizontal, 3).overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            }
            if missing {
                Text(store.absentDisk(entry) != nil ? "DÉBRANCHÉ" : "ABSENTE").font(Theme.mono(8, .bold)).foregroundColor(Theme.accent)
            }
            Button { store.play(entry) } label: {
                Text(playing ? "❚❚" : "▶").font(Theme.mono(11, .bold))
                    .foregroundColor(playing ? Theme.accent : Theme.ink)
                    .frame(width: 26, height: 20)
                    .overlay(Rectangle().stroke(playing ? Theme.accent : Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(missing)
        }
        .font(Theme.mono(10))
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(selected ? Theme.accent.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { store.selectedID = entry.id }
        .draggableFile(missing ? nil : Drag.takeFile(entry))
        .help("Glisser : dernier mixage exporté de la prise (sinon sa première piste), vers le Journal d'AZA, le Finder ou un DAW")
    }
}

// MARK: - Prise sélectionnée : ondes par piste, lecture, note

struct TakeDetail: View {
    @ObservedObject var store: Store
    @ObservedObject var player: Player
    @ObservedObject var waves: WaveCache
    let entry: TakeEntry
    let askTrash: () -> Void
    @Local private var exporting = false
    @Local private var askFlac = false

    private var loaded: Bool { player.takeID == entry.id }
    private var missing: Bool { store.missing.contains(entry.id) }
    private var position: Double { loaded ? player.position : 0 }
    private var duration: Double { loaded && player.duration > 0 ? player.duration : max(entry.seconds, 0.001) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button { store.play(entry) } label: {
                    Text(loaded && player.playing ? "❚❚" : "▶")
                        .font(Theme.mono(16, .bold))
                        .foregroundColor(Theme.bg)
                        .frame(width: 40, height: 32)
                        .background(missing ? Theme.dim : Theme.accent)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("p", modifiers: .command)
                .disabled(missing)
                .help("Lecture / pause (⌘P)")

                Text("\(Fmt.dur(position)) / \(Fmt.dur(entry.seconds))")
                    .font(Theme.mono(13, .bold))
                    .foregroundColor(loaded && player.playing ? Theme.accent : Theme.ink)
                    .frame(width: 120, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.stem).font(Theme.mono(10, .bold)).lineLimit(1).truncationMode(.middle)
                    Text(Fmt.full.string(from: entry.date) + (entry.auto ? " · autorec" : "") + (entry.retro ? " · rattrapage" : "") + (Archive.isArchived(entry) ? " · FLAC" : ""))
                        .font(Theme.mono(9)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button(entry.star ? "★ FAVORI" : "☆ FAVORI") { store.update(entry.id) { $0.star.toggle() } }
                    .buttonStyle(FlatButton(active: entry.star))
                Button("EXPORTER") { if loaded && player.playing { player.pause() }; exporting = true }
                    .buttonStyle(FlatButton())
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(missing)
                    .help("Mixage stéréo ou pistes séparées, toute la prise ou entre deux repères (⇧⌘E)")
                if Archive.canArchive(entry) {
                    Button("FLAC") { askFlac = true }
                        .buttonStyle(FlatButton())
                        .disabled(missing || store.recording || store.archiving != nil)
                        .help("Archiver cette prise en FLAC, sans perte (les WAV vont à la corbeille après vérification)")
                }
                Button("FINDER") { store.reveal(entry) }.buttonStyle(FlatButton()).disabled(missing)
                Button("CORBEILLE") { askTrash() }.buttonStyle(FlatButton())
            }

            if missing {
                Text(store.absentDisk(entry).map { "Disque « \($0) » débranché : rebranche-le pour écouter cette prise." }
                     ?? "Fichiers introuvables : déplacés ou effacés hors de Vigie.")
                    .font(Theme.mono(10)).foregroundColor(Theme.accent)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Button { store.play(entry) } label: {
                        Cassette(title: entry.session, line: Fmt.label.string(from: entry.date) + " · " + Fmt.dur(entry.seconds),
                                 seed: entry.stem, star: entry.star, progress: position / duration,
                                 angle: (position * 200).truncatingRemainder(dividingBy: 360))
                            .frame(width: 206, height: 130)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loaded && player.playing ? "Mettre en pause" : "Lire la prise")
                    .help("Lecture / pause")
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(Array(entry.files.enumerated()), id: \.offset) { i, path in
                                trackLine(i, path)
                            }
                        }
                    }
                    .frame(height: min(217, CGFloat(entry.files.count) * (laneHeight + 3)))
                }
            }

            if !entry.clipTimes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text(Theme.spaced("saturée")).font(Theme.mono(9, .bold)).foregroundColor(Theme.alarm)
                        ForEach(Array(entry.clipRanges.prefix(20).enumerated()), id: \.offset) { _, r in
                            Button("⚠ " + entry.clipRangeText(r, Fmt.dur)) { ensureLoaded(); if loaded { player.seek(max(0, r.start - 1)) } }
                                .buttonStyle(FlatButton())
                                .help("Réécouter une seconde avant la saturation")
                        }
                    }
                }
            }

            if !entry.markers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Caption("repères")
                        ForEach(Array(entry.markers.enumerated()), id: \.offset) { k, t in
                            HStack(spacing: 0) {
                                Button("◆\(k + 1)  \(Fmt.dur(t))") { ensureLoaded(); if loaded { player.seek(t) } }
                                    .buttonStyle(FlatButton())
                                    .help("Aller au repère \(k + 1)")
                                Button("×") { store.removeMarker(entry, t) }
                                    .buttonStyle(FlatButton())
                                    .help("Retirer ce repère (aussi dans les WAV)")
                            }
                        }
                    }
                }
            }

            TextField("Note : patch, tonalité, tempo, idée à reprendre…", text: Binding(
                get: { entry.note },
                set: { v in store.update(entry.id) { $0.note = v } }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.mono(11))
                .lineLimit(1...4)
                .padding(6)
                .background(Theme.panel)
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .confirmationDialog("Archiver cette prise en FLAC ?", isPresented: $askFlac) {
            Button("Archiver en FLAC") { store.archive([entry]) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("\(entry.files.count) fichier\(entry.files.count > 1 ? "s" : "") · " + ByteCountFormatter.string(fromByteCount: entry.urls.reduce(Int64(0)) { $0 + Archive.size($1) }, countStyle: .file)
                 + " de WAV. Sans perte, vérifié échantillon par échantillon ; les WAV vont ensuite à la corbeille du Finder.")
        }
        .sheet(isPresented: $exporting) {
            ExportSheet(entry: entry, player: player) { exporting = false }
        }
        .onAppear { waves.request(entry.files) }
        .onChange(of: entry.id) { _ in waves.request(entry.files) }
    }

    private var laneHeight: CGFloat { entry.files.count <= 2 ? 56 : (entry.files.count <= 4 ? 40 : 28) }

    @ViewBuilder
    private func trackLine(_ i: Int, _ path: String) -> some View {
        let label = i < entry.labels.count ? entry.labels[i] : URL(fileURLWithPath: path).lastPathComponent
        HStack(spacing: 6) {
            Text(label).font(Theme.mono(9, .bold)).lineLimit(1).truncationMode(.tail)
                .frame(width: 110, alignment: .leading)
                .contentShape(Rectangle())
                .draggableFile(URL(fileURLWithPath: path))
                .help("Glisser cette piste (WAV) vers le Journal d'AZA, le Finder ou un DAW")
            if let db = entry.peakDB(i) {
                let clip = entry.clipped.contains(i)
                Text(clip ? "SAT" : String(format: "%.0f", db))
                    .font(Theme.mono(9, .bold))
                    .foregroundColor(clip ? Theme.bg : db > -3 ? Theme.accent : Theme.muted)
                    .frame(width: 30)
                    .background(clip ? Theme.alarm : Color.clear)
                    .help(clip ? String(format: "Saturée (crête %.1f dBFS)", db) : String(format: "Crête %.1f dBFS", db))
            }
            Button("M") { ensureLoaded(); player.toggleMute(i) }
                .buttonStyle(FlatButton(active: loaded && player.muted.contains(i)))
                .help("Couper cette piste")
            Button("S") { ensureLoaded(); player.toggleSolo(i) }
                .buttonStyle(FlatButton(active: loaded && player.solo.contains(i)))
                .help("Écouter cette piste seule")
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Theme.panel
                    if let w = waves.peaks[path] {
                        WaveCanvas(values: w, color: Theme.ink.opacity(0.7),
                                   played: loaded ? position / duration : nil, bar: 2,
                                   markers: entry.markers.map { $0 / duration })
                    } else {
                        Text("calcul de l'onde…").font(Theme.mono(9)).foregroundColor(Theme.dim).padding(.leading, 8)
                    }
                    if loaded {
                        Rectangle().fill(Theme.accent).frame(width: 1)
                            .offset(x: g.size.width * CGFloat(position / duration))
                    }
                }
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    seek(Double(max(0, min(1, v.location.x / max(1, g.size.width)))))
                })
            }
            .frame(height: laneHeight)
        }
    }

    private func ensureLoaded() {
        guard !loaded else { return }
        do { try player.load(entry) } catch { store.message = "Lecture impossible : \(error.localizedDescription)" }
    }

    private func seek(_ frac: Double) {
        ensureLoaded()
        guard loaded else { return }
        player.seek(frac * player.duration)
    }
}
