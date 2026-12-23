import CryptoKit
import Darwin
import Foundation

/// Où en est un déplacement, pour l'interface.
struct MoveState: Equatable {
    var title: String
    var target: String              // Disk.id
    var sources: Set<String>
    var done = 0                    // prises arrivées
    var total: Int
    var fraction = 0.0              // copie et relecture comprises
    var left: Double?               // secondes restantes estimées
    var paused = false              // une prise est en cours : le disque est à elle
    var stopping = false
}

/// Tout ce qui appartient à une prise sur le disque.
enum TakeFiles {
    static func folder(_ e: TakeEntry) -> URL? { e.urls.first?.deletingLastPathComponent() }

    /// Exports faits depuis cette prise (`Exports/<stem>_…`).
    static func exports(_ e: TakeEntry) -> [URL] {
        guard let dir = Exporter.folder(e), !e.stem.isEmpty,
              let all = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return all.filter { $0.hasPrefix(e.stem + "_") }.sorted().map { dir.appendingPathComponent($0) }
    }

    /// Pistes et exports présents, sans la fiche.
    static func media(_ e: TakeEntry) -> [URL] {
        e.urls.filter { FileManager.default.fileExists(atPath: $0.path) } + exports(e)
    }

    static func size(_ e: TakeEntry) -> Int64 { media(e).reduce(0) { $0 + Archive.size($1) } }

    /// Il ne reste plus de fiche de prise dans ce dossier.
    static func noSheets(in dir: URL, except gone: Set<String> = []) -> Bool {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return !all.contains { $0.hasSuffix(Sheets.suffix) && !gone.contains(dir.appendingPathComponent($0).path) }
    }

    static func visible(_ dir: URL) -> [String]? {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.filter { $0 != ".DS_Store" }
    }
}

/// Déplace des prises vers le dossier d'un autre disque. Prise par prise :
/// copie en `.partiel`, relecture du nouveau disque et comparaison (SHA-256),
/// carnet mis à jour, et seulement alors l'original est retiré. Quoi qu'il
/// arrive (arrêt, disque arraché, plantage), une prise est toujours entière
/// quelque part.
final class Mover {
    struct Outcome {
        var moved = 0
        var bytes: Int64 = 0
        var failed: [String] = []
        var kept: [String] = []        // originaux impossibles à retirer
        var strangers = 0              // fichiers étrangers à Vigie laissés sur place
        var cancelled = false
    }
    private struct Cancelled: Error {}

    private let lock = NSLock()
    private var _cancel = false
    func cancel() { lock.lock(); _cancel = true; lock.unlock() }
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancel }

    /// Vrai pendant une prise : la copie attend.
    var paused: () -> Bool = { false }
    /// (prises arrivées, avancement 0…1, secondes restantes, en pause)
    var progress: (Int, Double, Double?, Bool) -> Void = { _, _, _, _ in }
    /// La prise est arrivée et vérifiée : le carnet doit pointer dessus et être
    /// écrit sur le disque avant de rendre la main. Faux : on ne retire rien.
    var commit: (TakeEntry, [String]) -> Bool = { _, _ in true }
    /// File où retirer les originaux (celle des fiches et des copies).
    var removal: DispatchQueue?
    /// Dossier à ne jamais retirer même vide (celui où une prise peut démarrer).
    var keep: URL?

    private var work: Int64 = 0, total: Int64 = 1, arrived = 0
    private var started = Date(), waited = 0.0, lastTick = Date.distantPast

    func run(_ takes: [TakeEntry], to base: URL) -> Outcome {
        var out = Outcome()
        let fm = FileManager.default
        total = max(1, takes.reduce(0) { $0 + TakeFiles.size($1) } * 2)
        started = Date()
        var sources: [URL] = []
        for e in takes {
            if cancelled { out.cancelled = true; break }
            guard let dir = TakeFiles.folder(e) else { continue }
            // Mêmes dossiers à l'arrivée : <Session>/<jour>/.
            let to = base.appendingPathComponent(dir.pathComponents.suffix(2).joined(separator: "/"), isDirectory: true)
            guard to.standardizedFileURL.path != dir.standardizedFileURL.path else { continue }
            let media = TakeFiles.media(e), size = media.reduce(Int64(0)) { $0 + Archive.size($1) }
            var made: [URL] = []
            let before = work
            do {
                guard media.count >= e.files.count, e.urls.allSatisfy({ fm.fileExists(atPath: $0.path) }) else {
                    throw VigieError("il manque des fichiers")
                }
                for src in media {
                    let sub = src.deletingLastPathComponent().lastPathComponent == "Exports" ? "Exports/" : ""
                    let dst = to.appendingPathComponent(sub + src.lastPathComponent)
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if try copy(src, dst) { made.append(dst) }
                }
                var arrivedTake = e
                arrivedTake.files = e.urls.map { to.appendingPathComponent($0.lastPathComponent).path }
                guard let data = Sheets.encode(arrivedTake), Sheets.write(arrivedTake, data) else { throw VigieError("fiche impossible à écrire") }
                made.append(Sheets.url(arrivedTake)!)
                guard commit(e, arrivedTake.files) else { throw VigieError("carnet impossible à écrire") }
                let old = media + [Sheets.url(e)].compactMap { $0 }
                (removal ?? DispatchQueue(label: "vigie.retrait")).sync {
                    for u in old where fm.fileExists(atPath: u.path) {
                        do { try fm.removeItem(at: u) } catch { out.kept.append(u.path) }
                    }
                }
                if !sources.contains(dir) { sources.append(dir) }
                out.moved += 1; out.bytes += size; arrived += 1
                work = before + size * 2
                tell(force: true)
            } catch {
                made.forEach { try? fm.removeItem(at: $0) }
                Self.prune(to, keep: keep)
                work = before + size * 2
                if error is Cancelled { out.cancelled = true; break }
                out.failed.append("\(Naming.day(e.date)) \(Naming.time(e.date)) : \(error.localizedDescription)")
                // Disque d'arrivée parti : inutile d'essayer les prises suivantes.
                if !Disks.isMounted(base.path) { break }
            }
        }
        (removal ?? DispatchQueue(label: "vigie.retrait")).sync {
            for dir in sources {
                Self.moveReport(dir, to: base.appendingPathComponent(dir.pathComponents.suffix(2).joined(separator: "/"), isDirectory: true))
                Self.prune(dir, keep: self.keep)
                if TakeFiles.noSheets(in: dir) { out.strangers += TakeFiles.visible(dir)?.count ?? 0 }
            }
        }
        return out
    }

    /// Copie vérifiée. Rend faux si le même fichier était déjà arrivé (un
    /// déplacement interrompu) ; un fichier différent du même nom est une erreur.
    private func copy(_ src: URL, _ dst: URL) throws -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) {
            guard Archive.size(src) == Archive.size(dst), try hash(src) == hash(dst) else {
                throw VigieError("\(dst.lastPathComponent) existe déjà là-bas, avec un autre contenu")
            }
            return false
        }
        let part = dst.appendingPathExtension("partiel")
        do {
            let a = open(src.path, O_RDONLY)
            guard a >= 0 else { throw Self.posix(src) }
            defer { close(a) }
            let b = open(part.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            guard b >= 0 else { throw Self.posix(dst) }
            var sha = SHA256()
            do {
                defer { close(b) }
                try read(a, src) { buf in
                    sha.update(bufferPointer: buf)
                    var off = 0
                    while off < buf.count {
                        let n = write(b, buf.baseAddress! + off, buf.count - off)
                        guard n > 0 else { throw Self.posix(dst) }
                        off += n
                    }
                }
                guard fsync(b) == 0 else { throw Self.posix(dst) }
                // Dates et étiquettes du Finder ; exFAT n'en garde qu'une partie.
                fcopyfile(a, b, nil, copyfile_flags_t(COPYFILE_METADATA))
            }
            guard try hash(part) == sha.finalize() else { throw VigieError("\(src.lastPathComponent) relu différent sur le nouveau disque") }
            try fm.moveItem(at: part, to: dst)
            return true
        } catch {
            try? fm.removeItem(at: part)
            throw error
        }
    }

    /// Relit le fichier depuis le disque, pas depuis la mémoire du système.
    private func hash(_ u: URL) throws -> SHA256.Digest {
        let f = open(u.path, O_RDONLY)
        guard f >= 0 else { throw Self.posix(u) }
        defer { close(f) }
        _ = fcntl(f, F_NOCACHE, 1)
        var sha = SHA256()
        try read(f, u) { sha.update(bufferPointer: $0) }
        return sha.finalize()
    }

    private func read(_ fd: Int32, _ u: URL, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let size = 4 << 20
        let mem = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16384)
        defer { mem.deallocate() }
        while true {
            try breathe()
            let n = Darwin.read(fd, mem, size)
            if n == 0 { return }
            guard n > 0 else { throw Self.posix(u) }
            try body(UnsafeRawBufferPointer(start: mem, count: n))
            work += Int64(n)
            tell()
        }
    }

    /// Entre deux blocs : arrêt demandé, ou prise en cours.
    private func breathe() throws {
        if cancelled { throw Cancelled() }
        guard paused() else { return }
        let t = Date()
        progress(arrived, min(1, Double(work) / Double(total)), nil, true)
        while paused() {
            if cancelled { throw Cancelled() }
            Thread.sleep(forTimeInterval: 0.2)
        }
        waited += Date().timeIntervalSince(t)
        tell(force: true)
    }

    private func tell(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastTick) > 0.1 else { return }
        lastTick = Date()
        let f = min(1, Double(work) / Double(total)), t = Date().timeIntervalSince(started) - waited
        progress(arrived, f, t > 2 && f > 0.01 ? t * (1 - f) / f : nil, false)
    }

    private static func posix(_ u: URL) -> Error { VigieError("\(u.lastPathComponent) : \(String(cString: strerror(errno)))") }

    /// Le compte rendu suit quand toutes les prises du jour sont parties ; les
    /// « Notes de jam » des deux côtés sont gardées.
    static func moveReport(_ from: URL, to: URL) {
        let fm = FileManager.default
        guard TakeFiles.noSheets(in: from), fm.fileExists(atPath: to.path) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: from.path)) ?? [] where name.hasSuffix("_compte-rendu.md") {
            let a = from.appendingPathComponent(name), b = to.appendingPathComponent(name)
            guard let src = try? String(contentsOf: a, encoding: .utf8) else { continue }
            var text = src
            if let dst = try? String(contentsOf: b, encoding: .utf8) {
                let mine = JamReport.existingNotes(src), theirs = JamReport.existingNotes(dst)
                text = dst
                if !mine.isEmpty, !theirs.contains(mine), let r = dst.range(of: JamReport.notesHeading) {
                    text = dst[..<r.upperBound] + "\n\n" + (theirs.isEmpty ? mine : theirs + "\n\n" + mine) + "\n"
                }
            }
            guard (try? text.write(to: b, atomically: true, encoding: .utf8)) != nil,
                  (try? String(contentsOf: b, encoding: .utf8)) == text else { continue }
            try? fm.removeItem(at: a)
        }
    }

    /// Retire les dossiers devenus vides : Exports, jour, session. Jamais plus haut.
    static func prune(_ day: URL, keep: URL?) {
        let fm = FileManager.default
        for d in [day.appendingPathComponent("Exports"), day, day.deletingLastPathComponent()] {
            if let keep, (keep.path + "/").hasPrefix(d.path + "/") { continue }
            guard let v = TakeFiles.visible(d), v.isEmpty else { continue }
            try? fm.removeItem(at: d.appendingPathComponent(".DS_Store"))
            rmdir(d.path)          // refuse un dossier qui ne serait pas vide
        }
    }
}

/// Mise à la corbeille de sessions entières.
enum Binner {
    /// Ce qui part, regroupé : un dossier dont tout le contenu part y va d'un
    /// seul bloc (il se retrouve tel quel dans la corbeille) ; s'il contient
    /// autre chose, seuls les fichiers de Vigie partent.
    static func plan(_ takes: [TakeEntry], floors: Set<String>) -> [URL] {
        let fm = FileManager.default
        var set = Set<String>()
        var days = Set<URL>()
        for e in takes {
            for u in TakeFiles.media(e) + [Sheets.url(e)].compactMap({ $0 }) where fm.fileExists(atPath: u.path) { set.insert(u.path) }
            if let d = TakeFiles.folder(e), fm.fileExists(atPath: d.path) { days.insert(d) }
        }
        for d in days where TakeFiles.noSheets(in: d, except: set) {
            for n in TakeFiles.visible(d) ?? [] where n.hasSuffix("_compte-rendu.md") { set.insert(d.appendingPathComponent(n).path) }
        }
        func fold(_ d: URL) {
            guard !floors.contains(d.path), let v = TakeFiles.visible(d), !v.isEmpty else { return }
            let inside = v.map { d.appendingPathComponent($0).path }
            // Un sous-dossier vide ne retient rien (Exports sans export).
            guard inside.allSatisfy({ set.contains($0) || TakeFiles.visible(URL(fileURLWithPath: $0))?.isEmpty == true }) else { return }
            set.subtract(inside); set.insert(d.path)
        }
        for d in days { fold(d.appendingPathComponent("Exports")); fold(d) }
        for s in Set(days.map { $0.deletingLastPathComponent() }) { fold(s) }
        return set.sorted().map { URL(fileURLWithPath: $0) }
    }

    /// Rend la première erreur, s'il y en a. Jamais d'effacement définitif.
    static func run(_ urls: [URL]) -> Error? {
        var first: Error?
        for u in urls {
            do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch { first = first ?? error }
        }
        return first
    }
}
