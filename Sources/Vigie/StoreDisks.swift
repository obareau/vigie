import AppKit
import Foundation

/// Des prises qu'on range, déplace ou jette ensemble : une session, ou un seul de ses jours.
struct Lot: Identifiable {
    let id: String
    let title: String
    let day: String?            // nil : toute la session
    let takes: [TakeEntry]      // la plus récente d'abord

    var seconds: Double { takes.reduce(0) { $0 + $1.seconds } }
    var stars: Int { takes.filter(\.star).count }
    var disks: [String] {
        var seen: [String] = []
        for t in takes { if let f = t.files.first { let d = Disks.id(of: f); if !seen.contains(d) { seen.append(d) } } }
        return seen
    }

    /// Toutes les sessions du carnet, la plus récente d'abord.
    static func sessions(_ carnet: [TakeEntry]) -> [Lot] {
        var order: [String] = [], by: [String: [TakeEntry]] = [:]
        for e in carnet {
            let k = JamReport.group(e).session
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(e)
        }
        return order.map { Lot(id: $0, title: by[$0]![0].session, day: nil, takes: by[$0]!) }
    }

    /// Les jours d'une session, le plus récent d'abord.
    var days: [Lot] {
        var order: [String] = [], by: [String: [TakeEntry]] = [:]
        for e in takes {
            let k = Naming.day(e.date)
            if by[k] == nil { order.append(k) }
            by[k, default: []].append(e)
        }
        return order.map { Lot(id: id + "/" + $0, title: title, day: $0, takes: by[$0]!) }
    }

    /// « 2 sessions » n'existe pas : un lot se dit par son nom, et son jour.
    var label: String { day.map { "\(title) · \($0)" } ?? title }
}

func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n > 1 ? "s" : "")" }

extension Store {
    // MARK: Où va la prochaine prise

    /// Le disque de travail est débranché.
    var baseAbsent: Bool { !mountedIDs.contains(Disks.id(of: baseFolder.path)) }
    /// Là où s'écrit vraiment la prochaine prise : le dossier de travail, ou ce
    /// Mac s'il est débranché. On ne perd pas une jam pour un câble.
    var activeBase: URL { baseAbsent ? URL(fileURLWithPath: Settings.macFolder, isDirectory: true) : baseFolder }

    /// Tous les dossiers de prises connus, celui de travail d'abord.
    var allFolders: [URL] {
        var out = [baseFolder]
        for p in [Settings.macFolder] + settings.folders where !out.contains(where: { $0.path == p }) {
            out.append(URL(fileURLWithPath: p, isDirectory: true))
        }
        return out
    }

    static func nested(_ a: URL, _ b: URL) -> Bool {
        let x = a.standardizedFileURL.path + "/", y = b.standardizedFileURL.path + "/"
        return x.hasPrefix(y) || y.hasPrefix(x)
    }

    /// Le dossier des prises sur un disque : celui déjà utilisé, sinon « Vigie » à sa racine.
    func folder(on id: String) -> URL {
        if let u = allFolders.first(where: { Disks.id(of: $0.path) == id }), backupFolder.map({ !Self.nested($0, u) }) ?? true { return u }
        if id == "/" { return URL(fileURLWithPath: Settings.macFolder, isDirectory: true) }
        let root = URL(fileURLWithPath: id, isDirectory: true)
        let u = root.appendingPathComponent("Vigie", isDirectory: true)
        // La copie de sauvegarde occupe déjà cette place : les originaux n'y vont jamais.
        if let b = backupFolder, Self.nested(b, u) { return root.appendingPathComponent("Vigie prises", isDirectory: true) }
        return u
    }

    var workingDisk: String { Disks.id(of: activeBase.path) }
    var backupDisk: String? { backupFolder.map { Disks.id(of: $0.path) } }

    func work(on id: String) { work(in: folder(on: id)) }

    func work(in url: URL) {
        guard !recording else { return }
        if let b = backupFolder, Self.nested(b, url) {
            message = "C'est le dossier de COPIE : les prises ne peuvent pas s'y écrire. Choisis-en un autre, ou retire d'abord la copie."
            return
        }
        // Un essai d'écriture maintenant plutôt qu'une prise ratée plus tard.
        let probe = url.appendingPathComponent(".vigie-essai")
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data([0]).write(to: probe)
            try? FileManager.default.removeItem(at: probe)
        } catch {
            message = "Impossible d'écrire sur « \(Disks.name(of: Disks.id(of: url.path))) » : \(error.localizedDescription)"
            return
        }
        remember(baseFolder); remember(url)
        baseFolder = url
        message = backupDisk == Disks.id(of: url.path)
            ? "Les prises et leur COPIE sont maintenant sur le même disque : la copie ne protège plus d'une panne." : nil
        refreshMounts()
        persist()
        refreshDisk()
        rescan()
    }

    private func remember(_ u: URL) {
        if u.path != Settings.macFolder, !settings.folders.contains(u.path) { settings.folders.append(u.path) }
    }

    // MARK: Disques qui vont et viennent

    func refreshMounts() {
        let on = Disks.mounted()
        guard on != mountedIDs else { return }
        let was = baseAbsent
        mountedIDs = on
        if was != baseAbsent { pushConfig(); refreshDisk() }
    }

    func disksChanged() {
        refreshMounts()
        refreshMissing()
        repairReturned()
        rescan()
        syncBackup()
        refreshDisk()
        refreshDisks()
    }

    func refreshDisks() {
        let carnetDisks = Set(carnet.compactMap { $0.files.first.map(Disks.id(of:)) }).union(allFolders.map { Disks.id(of: $0.path) })
        DispatchQueue.global(qos: .userInitiated).async {
            var list = Disks.list()
            // Ceux qui portent des prises mais ne sont pas là : en fantôme, pour savoir lequel rebrancher.
            let on = Disks.mounted()
            for id in carnetDisks.sorted() where !on.contains(id) {
                list.append(Disk(id: id, name: Disks.name(of: id), kind: "DÉBRANCHÉ", present: false))
            }
            DispatchQueue.main.async { if self.disks != list { self.disks = list } }
        }
    }

    /// Place prise par chaque prise, exports compris (en tâche de fond).
    func refreshSizes() {
        let all = carnet, on = Disks.mounted()
        DispatchQueue.global(qos: .userInitiated).async {
            var m: [UUID: Int64] = [:]
            for e in all { if let f = e.files.first, on.contains(Disks.id(of: f)) { m[e.id] = TakeFiles.size(e) } }
            DispatchQueue.main.async { if self.sizes != m { self.sizes = m } }
        }
    }

    /// Le nom du disque débranché qui porte cette prise, sinon nil.
    func absentDisk(_ e: TakeEntry) -> String? {
        guard let f = e.files.first else { return nil }
        let id = Disks.id(of: f)
        return mountedIDs.contains(id) ? nil : Disks.name(of: id)
    }

    /// Une prise coupée par un disque arraché : son en-tête WAV n'a pas pu
    /// être écrit. Au retour du disque, on répare ce qui y est.
    func repairReturned() {
        let back = carnet.filter { e in settings.toRepair.contains(e.id) && e.files.first.map(Disks.isMounted) == true }
        guard !back.isEmpty else { return }
        settings.toRepair.removeAll { id in back.contains { $0.id == id } }
        settings.save()
        DispatchQueue.global(qos: .userInitiated).async {
            for e in back {
                let ok = e.urls.filter { (Wav.repair($0) ?? 0) > 0 }
                let m = Sheets.measure(ok)
                if !e.markers.isEmpty { ok.forEach { Wav.writeCues($0, e.markers.filter { $0 <= m.seconds }) } }
                DispatchQueue.main.async {
                    guard !ok.isEmpty else { self.message = "\(e.stem) : rien n'avait été écrit avant le débranchement."; return }
                    self.waves.forget(e.files)
                    self.update(e.id) {
                        $0.labels = zip($0.files, $0.labels).filter { f, _ in ok.contains { $0.path == f } }.map(\.1)
                        $0.files = ok.map(\.path)
                        $0.seconds = m.seconds; $0.overview = m.overview; $0.recovered = true
                        $0.markers = $0.markers.filter { $0 <= m.seconds }
                    }
                    self.waves.request(ok.map(\.path))
                    self.message = "Disque revenu : la prise de \(Naming.time(e.date)) est réparée (\(Fmt.dur(m.seconds)))."
                    self.refreshMissing()
                }
            }
        }
    }

    // MARK: Déplacer et jeter

    /// Aucune opération sur les fichiers en cours ; sinon le dit.
    var idleDisks: Bool {
        if moving != nil { message = "Attends la fin du déplacement en cours."; return false }
        if trashing { message = "Attends la fin de la mise à la corbeille."; return false }
        return true
    }

    /// Les prises du lot qui ont à bouger pour aller sur ce disque, et qu'on peut lire.
    func movable(_ lot: Lot, to id: String) -> [TakeEntry] {
        lot.takes.filter { e in
            guard let f = e.files.first else { return false }
            return Disks.id(of: f) != id && absentDisk(e) == nil && !missing.contains(e.id)
        }
    }

    func size(_ takes: [TakeEntry]) -> Int64 { takes.reduce(0) { $0 + (sizes[$1.id] ?? TakeFiles.size($1)) } }

    /// Pourquoi ce déplacement ne peut pas se faire, sinon nil.
    func refusal(_ lot: Lot, to disk: Disk) -> String? {
        if !disk.present { return "« \(disk.name) » est débranché." }
        let takes = movable(lot, to: disk.id)
        if takes.isEmpty { return "\(lot.label) : rien à déplacer vers « \(disk.name) »." }
        let need = size(takes) + 200_000_000
        if disk.free < need { return "Pas assez de place sur « \(disk.name) » : il faut \(Disks.bytes(need)), il reste \(Disks.bytes(disk.free))." }
        return nil
    }

    func move(_ lot: Lot, to disk: Disk) {
        guard idleDisks else { return }
        if archiving != nil { message = "Attends la fin de l'archivage FLAC."; return }
        if let r = refusal(lot, to: disk) { message = r; return }
        // Les plus anciennes d'abord : si on arrête, ce qui reste est récent.
        let takes = Array(movable(lot, to: disk.id).reversed())
        let base = folder(on: disk.id)
        remember(base); settings.save()
        message = nil
        moving = MoveState(title: lot.label, target: disk.id, sources: Set(takes.compactMap { $0.files.first.map(Disks.id(of:)) }), total: takes.count)

        let m = Mover()
        mover = m
        m.removal = backup.queue
        m.keep = Naming.folder(base: activeBase, session: session, date: Date())
        m.paused = { [backup] in backup.recording }
        m.progress = { [weak self] done, f, left, paused in
            DispatchQueue.main.async {
                guard let self, self.moving != nil else { return }
                self.moving?.done = done; self.moving?.fraction = f; self.moving?.left = left; self.moving?.paused = paused
            }
        }
        m.commit = { [weak self] e, files in
            DispatchQueue.main.sync {
                guard let self, let i = self.carnet.firstIndex(where: { $0.id == e.id }) else { return false }
                if self.player.takeID == e.id { self.player.unload() }
                let now = self.carnet[i]
                self.backup.forget([e.id])
                self.carnet[i].files = files
                guard CarnetFile.save(self.carnet) else { self.carnet[i].files = now.files; return false }
                self.waves.forget(now.files)
                if self.selectedID == e.id { self.waves.request(files) }
                // Repères posés pendant la copie : les WAV déplacés ne les ont pas.
                if now.markers != e.markers { files.forEach { Wav.writeCues(URL(fileURLWithPath: $0), now.markers) } }
                return true
            }
        }
        moveQueue.async {
            let r = m.run(takes, to: base)
            DispatchQueue.main.async { self.moveEnd(r, disk, takes.count) }
        }
    }

    func stopMove() { moving?.stopping = true; mover?.cancel() }

    private func moveEnd(_ r: Mover.Outcome, _ disk: Disk, _ total: Int) {
        moving = nil
        mover = nil
        // Comptes rendus et copie reprennent, prises à leur nouvelle place.
        carnet = carnet
        var m = r.moved > 0 ? "\(plural(r.moved, "prise")) sur « \(disk.name) » (\(Disks.bytes(r.bytes))), copie relue et comparée." : "Rien n'a été déplacé."
        if r.cancelled { m += " Arrêté : \(plural(total - r.moved, "prise")) à leur place d'origine." }
        if !r.failed.isEmpty { m += " Échec, originaux gardés : " + r.failed.prefix(3).joined(separator: " · ") + (r.failed.count > 3 ? "…" : "") }
        if !r.kept.isEmpty { m += " Originaux impossibles à retirer : \(r.kept.count)." }
        if r.strangers > 0 { m += " Dans l'ancien dossier, Vigie a laissé \(plural(r.strangers, "élément")) qui ne \(r.strangers > 1 ? "viennent" : "vient") pas d'elle." }
        // Une nouvelle arrivée entre-temps (prise coupée, saturée) reste lisible.
        message = message.map { $0 + " · " + m } ?? m
        disksChanged()
    }

    /// Prises du lot qu'on peut jeter : disque branché.
    func trashable(_ lot: Lot) -> [TakeEntry] { lot.takes.filter { absentDisk($0) == nil } }

    /// Met les sessions à la corbeille du Finder ; la COPIE n'est pas touchée.
    func trash(_ lot: Lot) {
        guard idleDisks else { return }
        guard !recording else { message = "Pas de corbeille pendant une prise."; return }
        if archiving != nil { message = "Attends la fin de l'archivage FLAC."; return }
        let takes = trashable(lot)
        guard !takes.isEmpty else { return }
        if takes.contains(where: { $0.id == player.takeID }) { player.unload() }
        trashing = true
        let floors = Set(allFolders.map(\.path) + mountedIDs)
        // Sur la file des fiches : aucune fiche n'est réécrite dans un dossier qui s'en va.
        backup.queue.async {
            let err = Binner.run(Binner.plan(takes, floors: floors))
            let fm = FileManager.default
            let gone = Set(takes.filter { e in !e.files.contains { fm.fileExists(atPath: $0) } }.map(\.id))
            for d in Set(takes.compactMap(TakeFiles.folder)) { Mover.prune(d, keep: nil) }
            DispatchQueue.main.async {
                self.trashing = false
                self.carnet.removeAll { gone.contains($0.id) }
                takes.forEach { self.waves.forget($0.files) }
                if self.selected == nil { self.selectedID = self.carnet.first?.id }
                var m = gone.isEmpty ? "Rien n'a été jeté." : "\(lot.label) : \(plural(gone.count, "prise")) à la corbeille du Finder. La place se libère quand tu la vides."
                if let err { m += " \(plural(takes.count - gone.count, "prise")) \(takes.count - gone.count > 1 ? "restent" : "reste") en place : \(err.localizedDescription)" }
                self.message = m
                self.refreshMissing(); self.refreshDisk()
            }
        }
    }
}
