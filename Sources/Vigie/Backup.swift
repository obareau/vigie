import AVFoundation
import Foundation

// MARK: - Fiche de prise

/// Fiche posée à côté des WAV d'une prise (`<stem>.vigie.json`) : session,
/// date, pistes, repères, note, favori. Le dossier se décrit tout seul : copié
/// ailleurs, sauvegardé, ou si le carnet est perdu, Vigie le relit.
struct TakeSheet: Codable {
    var vigie = 1
    var id = UUID()
    var date = Date()
    var session = ""
    var stem = ""
    var files: [String] = []      // noms de fichiers, dans le dossier de la fiche
    var labels: [String] = []
    var seconds: Double = 0
    var markers: [Double] = []
    var star = false
    var note = ""
    var auto = false
    var retro = false
    var recovered = false
    var aza: Int?                 // session AZA liée (lu par AZA)
    var peaks: [Float] = []       // crête par piste, linéaire
    var clipped: [Int] = []       // pistes saturées
    var clipTimes: [Double] = []

    init(_ e: TakeEntry) {
        id = e.id; date = e.date; session = e.session; stem = e.stem
        files = e.files.map { ($0 as NSString).lastPathComponent }
        labels = e.labels; seconds = e.seconds; markers = e.markers
        star = e.star; note = e.note; auto = e.auto; retro = e.retro; recovered = e.recovered
        aza = e.azaSession
        peaks = e.peaks; clipped = e.clipped; clipTimes = e.clipTimes
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        guard let i = try? c.decode(UUID.self, forKey: .id) else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "fiche sans identifiant")
        }
        id = i
        vigie = get(.vigie, 1)
        date = get(.date, Date())
        session = get(.session, "")
        stem = get(.stem, "")
        files = get(.files, [])
        labels = get(.labels, [])
        seconds = get(.seconds, 0)
        markers = get(.markers, [])
        star = get(.star, false)
        note = get(.note, "")
        auto = get(.auto, false)
        retro = get(.retro, false)
        recovered = get(.recovered, false)
        aza = (try? c.decodeIfPresent(Int.self, forKey: .aza)) ?? nil
        peaks = get(.peaks, [])
        clipped = get(.clipped, [])
        clipTimes = get(.clipTimes, [])
    }
}

enum Sheets {
    static let suffix = ".vigie.json"

    /// La fiche d'une prise : dans le dossier de son premier fichier.
    static func url(_ e: TakeEntry) -> URL? {
        guard let first = e.files.first, !e.stem.isEmpty else { return nil }
        return URL(fileURLWithPath: first).deletingLastPathComponent().appendingPathComponent(e.stem + suffix)
    }

    static func encode(_ e: TakeEntry) -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try? enc.encode(TakeSheet(e))
    }

    /// Écrit la fiche si elle a changé. Jamais dans un dossier disparu.
    @discardableResult
    static func write(_ e: TakeEntry, _ data: Data) -> Bool {
        guard let u = url(e), FileManager.default.fileExists(atPath: u.deletingLastPathComponent().path) else { return false }
        if (try? Data(contentsOf: u)) == data { return true }
        return (try? data.write(to: u, options: .atomic)) != nil
    }

    /// Toutes les fiches sous `folder`, transformées en entrées de carnet.
    /// `known` : prises déjà au carnet avec leurs fichiers en place (pas besoin
    /// de recalculer leur onde).
    static func scan(_ folder: URL, skip known: Set<UUID>) -> [TakeEntry] {
        let fm = FileManager.default
        guard let it = fm.enumerator(at: folder, includingPropertiesForKeys: nil,
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var out: [TakeEntry] = []
        for case let u as URL in it where u.lastPathComponent.hasSuffix(suffix) {
            guard let data = try? Data(contentsOf: u), let s = try? dec.decode(TakeSheet.self, from: data) else { continue }
            let dir = u.deletingLastPathComponent()
            var e = TakeEntry()
            e.id = s.id; e.date = s.date; e.session = s.session; e.stem = s.stem
            e.markers = s.markers; e.star = s.star; e.note = s.note
            e.auto = s.auto; e.retro = s.retro; e.recovered = s.recovered; e.azaSession = s.aza
            e.peaks = s.peaks; e.clipped = s.clipped; e.clipTimes = s.clipTimes
            for (i, name) in s.files.enumerated() {
                let f = dir.appendingPathComponent(name)
                guard fm.fileExists(atPath: f.path) else { continue }
                e.files.append(f.path)
                e.labels.append(i < s.labels.count ? s.labels[i] : name)
            }
            guard !e.files.isEmpty else { continue }
            e.seconds = s.seconds
            if !known.contains(e.id) {
                let m = measure(e.urls)
                e.overview = m.overview
                if m.seconds > 0 { e.seconds = m.seconds }
            }
            out.append(e)
        }
        return out
    }

    /// Durée et onde de survol (600 colonnes) d'un jeu de fichiers.
    static func measure(_ urls: [URL]) -> (seconds: Double, overview: [UInt8]) {
        var seconds = 0.0
        var wave: [Float] = []
        for u in urls {
            if let f = try? AVAudioFile(forReading: u) {
                seconds = max(seconds, Double(f.length) / f.fileFormat.sampleRate)
            }
            let w = WaveCache.load(u, bins: 600) ?? []
            if wave.isEmpty { wave = w } else { for k in 0..<min(wave.count, w.count) { wave[k] = max(wave[k], w[k]) } }
        }
        return (seconds, wave.map { UInt8(Wave.level($0) * 255) })
    }
}

// MARK: - Copie sur un second disque

enum BackupState: Equatable {
    case off                    // pas de dossier de copie
    case ok(free: Int64)        // tout est copié
    case copying(takes: Int)
    case waiting                // une prise est en cours : on attend sa fin
    case absent                 // disque débranché : on copiera à son retour
    case failed(String)
}

/// Copie chaque prise (WAV + fiche) dans un second dossier, en reproduisant
/// `<Session>/<jour>/`. Sans état à garder : à chaque passage on compare les
/// tailles, et on copie ce qui manque. Un fichier en cours de copie porte
/// l'extension `.partiel` : jamais de copie tronquée qui aurait l'air complète.
/// Le dossier de copie n'est jamais créé par Vigie : s'il manque, c'est que
/// le disque est débranché (sinon on écrirait sous /Volumes sur le disque interne).
final class Backup {
    /// File unique pour les fiches et les copies : une fiche est toujours
    /// écrite avant d'être copiée.
    let queue = DispatchQueue(label: "vigie.copie", qos: .utility)
    var report: (BackupState) -> Void = { _ in }

    /// Vrai pendant une prise : la copie s'arrête entre deux fichiers pour
    /// laisser le disque à l'enregistrement.
    var recording: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _recording }
        set { lock.lock(); _recording = newValue; lock.unlock() }
    }
    private var _recording = false
    private let lock = NSLock()
    private var written: [UUID: Data] = [:]     // dernière fiche écrite, par prise

    /// Met les fiches à jour puis copie ce qui manque. Appelé depuis le fil principal.
    func sync(_ entries: [TakeEntry], to dest: URL?) {
        let sheets = entries.compactMap { e in Sheets.encode(e).map { (e, $0) } }
        queue.async {
            for (e, data) in sheets where self.written[e.id] != data {
                if Sheets.write(e, data) { self.written[e.id] = data }
            }
            self.pass(entries, dest)
        }
    }

    /// Ces prises ont changé de dossier : leur fiche est à comparer de nouveau.
    func forget(_ ids: [UUID]) { queue.async { ids.forEach { self.written[$0] = nil } } }

    private func pass(_ entries: [TakeEntry], _ dest: URL?) {
        guard let dest else { report(.off); return }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue else { report(.absent); return }

        // Ce qui manque, prise par prise.
        var todo: [(src: URL, dst: URL)] = []
        var takes = 0
        for e in entries {
            var urls = e.urls
            if let s = Sheets.url(e) { urls.append(s) }
            var missing = false
            for src in urls {
                guard let ss = size(src) else { continue }      // source disparue : rien à copier
                let dst = dest.appendingPathComponent(relative(src))
                if size(dst) != ss || (src.lastPathComponent.hasSuffix(Sheets.suffix) && !same(src, dst)) {
                    todo.append((src, dst)); missing = true
                }
            }
            if missing { takes += 1 }
        }
        guard !todo.isEmpty else { report(.ok(free: free(dest))); return }
        if recording { report(.waiting); return }
        report(.copying(takes: takes))

        for (src, dst) in todo {
            if recording { report(.waiting); return }
            guard fm.fileExists(atPath: dest.path) else { report(.absent); return }
            let part = dst.appendingPathExtension("partiel")
            do {
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: part)
                try fm.copyItem(at: src, to: part)
                if fm.fileExists(atPath: dst.path) {
                    _ = try fm.replaceItemAt(dst, withItemAt: part)
                } else {
                    try fm.moveItem(at: part, to: dst)
                }
            } catch {
                try? fm.removeItem(at: part)
                guard fm.fileExists(atPath: dest.path) else { report(.absent); return }
                report(.failed("Copie impossible de \(src.lastPathComponent) : \(error.localizedDescription)"))
                return
            }
        }
        report(.ok(free: free(dest)))
    }

    /// `<Session>/<jour>/<fichier>` : les trois derniers éléments du chemin.
    private func relative(_ u: URL) -> String {
        u.pathComponents.suffix(3).joined(separator: "/")
    }

    private func size(_ u: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value
    }

    private func same(_ a: URL, _ b: URL) -> Bool {
        guard let x = try? Data(contentsOf: a), let y = try? Data(contentsOf: b) else { return false }
        return x == y
    }

    private func free(_ u: URL) -> Int64 {
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}
