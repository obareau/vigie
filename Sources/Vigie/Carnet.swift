import Foundation

/// Une prise du carnet. Décodage tolérant : un champ ajouté plus tard ne
/// doit jamais empêcher de relire un ancien carnet.
struct TakeEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var session = ""
    var stem = ""
    var files: [String] = []
    var labels: [String] = []
    var seconds: Double = 0
    var overview: [UInt8] = []
    var auto = false
    var retro = false
    var star = false
    var note = ""
    var markers: [Double] = []
    var recovered = false
    var azaSession: Int?        // identifiant de la session AZA liée
    var peaks: [Float] = []     // crête par piste (linéaire), vide pour une prise d'avant 1.5
    var clipped: [Int] = []     // pistes qui ont saturé
    var clipTimes: [Double] = [] // instants de saturation (s)

    var saturated: Bool { !clipped.isEmpty }
    /// Instants de saturation regroupés : ceux à moins de 1,5 s d'écart forment une plage.
    var clipRanges: [(start: Double, end: Double)] {
        var out: [(start: Double, end: Double)] = []
        for t in clipTimes.sorted() {
            if let last = out.last, t - last.end <= 1.5 { out[out.count - 1].end = t } else { out.append((t, t)) }
        }
        return out
    }
    func clipRangeText(_ r: (start: Double, end: Double), _ fmt: (Double) -> String) -> String {
        r.end - r.start < 0.5 ? fmt(r.start) : fmt(r.start) + "–" + fmt(r.end + 1)
    }
    func peakDB(_ i: Int) -> Double? {
        i < peaks.count ? Double(20 * log10(max(peaks[i], 1e-6))) : nil
    }

    init() {}

    init(_ r: TakeResult) {
        id = r.info.id
        date = r.info.date
        session = r.info.session
        stem = r.info.stem
        files = r.info.files.map(\.path)
        labels = r.info.labels
        seconds = r.rate > 0 ? Double(r.frames) / r.rate : 0
        overview = r.overview
        auto = r.info.auto
        retro = r.info.retro
        markers = r.markers
        peaks = r.peaks
        clipped = r.clips.indices.filter { r.clips[$0] > 0 }
        clipTimes = r.clipTimes
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        id = get(.id, UUID())
        date = get(.date, Date())
        session = get(.session, "")
        stem = get(.stem, "")
        files = get(.files, [])
        labels = get(.labels, [])
        seconds = get(.seconds, 0)
        overview = get(.overview, [])
        auto = get(.auto, false)
        retro = get(.retro, false)
        star = get(.star, false)
        note = get(.note, "")
        markers = get(.markers, [])
        recovered = get(.recovered, false)
        azaSession = (try? c.decodeIfPresent(Int.self, forKey: .azaSession)) ?? nil
        peaks = get(.peaks, [])
        clipped = get(.clipped, [])
        clipTimes = get(.clipTimes, [])
    }

    var urls: [URL] { files.map { URL(fileURLWithPath: $0) } }
}

enum CarnetFile {
    static var url: URL { Settings.url.deletingLastPathComponent().appendingPathComponent("carnet.json") }

    static func load() -> [TakeEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([TakeEntry].self, from: data)) ?? []
    }

    @discardableResult
    static func save(_ entries: [TakeEntry]) -> Bool {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(entries) else { return false }
        // Une copie de l'ancien carnet avant d'écraser : jamais de perte.
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let bak = url.deletingPathExtension().appendingPathExtension("bak.json")
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

/// Prise en cours d'écriture, notée sur le disque dès son début : si Vigie
/// s'arrête net (plantage, coupure de courant), on sait au lancement suivant
/// quels fichiers réparer et remettre dans le carnet.
struct PendingTake: Codable {
    var id: UUID
    var date: Date
    var session: String
    var stem: String
    var files: [String]
    var labels: [String]
    var auto: Bool
    var markers: [Double]

    static var url: URL { Settings.url.deletingLastPathComponent().appendingPathComponent("prise-en-cours.json") }

    static func load() -> PendingTake? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(PendingTake.self, from: data)
    }
    func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(self) { try? data.write(to: Self.url, options: .atomic) }
    }
    static func clear() { try? FileManager.default.removeItem(at: url) }

    /// Répare les fichiers et en fait une entrée de carnet.
    func recover() -> TakeEntry? {
        var e = TakeEntry()
        e.id = id; e.date = date; e.session = session; e.stem = stem; e.auto = auto
        var kept: [String] = [], keptLabels: [String] = []
        var seconds = 0.0
        var wave: [Float] = []
        for (i, p) in files.enumerated() {
            let url = URL(fileURLWithPath: p)
            guard let s = Wav.repair(url), s > 0 else { continue }
            kept.append(p)
            keptLabels.append(i < labels.count ? labels[i] : url.lastPathComponent)
            seconds = max(seconds, s)
            let w = WaveCache.load(url, bins: 600) ?? []
            if wave.isEmpty { wave = w } else { for k in 0..<min(wave.count, w.count) { wave[k] = max(wave[k], w[k]) } }
        }
        guard !kept.isEmpty else { return nil }
        let marks = markers.filter { $0 <= seconds }
        if !marks.isEmpty { kept.forEach { Wav.writeCues(URL(fileURLWithPath: $0), marks) } }
        e.files = kept; e.labels = keptLabels; e.seconds = seconds; e.markers = marks
        e.overview = wave.map { UInt8(Wave.level($0) * 255) }
        e.recovered = true
        e.note = "Récupérée après une interruption de Vigie."
        return e
    }
}
