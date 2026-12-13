import Foundation

/// Règle de nommage : <Session>/<AAAA-MM-JJ>/<Session>_<AAAA-MM-JJ>_<HHhMMmSS>_T01_<Piste>.wav
/// Une paire stéréo devient un seul fichier « T01-02 ». Pas de « : » (le
/// Finder les affiche en « / »), date ISO pour le tri.
enum Naming {
    static func clean(_ s: String, fallback: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var out = String(s.unicodeScalars.map { banned.contains($0) ? "-" : Character($0) })
        out = out.trimmingCharacters(in: .whitespaces)
        out = out.split(whereSeparator: { $0 == " " }).joined(separator: "-")
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return out.isEmpty ? fallback : String(out.prefix(60))
    }

    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = f
        return d
    }
    private static let dayF = formatter("yyyy-MM-dd")
    private static let timeF = formatter("HH'h'mm'm'ss")

    static func day(_ d: Date) -> String { dayF.string(from: d) }
    static func time(_ d: Date) -> String { timeF.string(from: d) }

    static func takeBase(session: String, date: Date) -> String {
        "\(clean(session, fallback: "Session"))_\(day(date))_\(time(date))"
    }

    static func folder(base: URL, session: String, date: Date) -> URL {
        base.appendingPathComponent(clean(session, fallback: "Session"), isDirectory: true)
            .appendingPathComponent(day(date), isDirectory: true)
    }

    /// « T01 » pour une piste, « T01-02 » pour une paire stéréo.
    static func label(_ chans: [Int]) -> String {
        chans.count == 2 ? String(format: "T%02d-%02d", chans[0] + 1, chans[1] + 1) : String(format: "T%02d", chans[0] + 1)
    }

    struct Plan {
        let stem: String
        let dir: URL
        let files: [(chans: [Int], url: URL, label: String)]
    }

    /// Un fichier par groupe ; si un nom existe déjà (deux prises la même
    /// seconde), toute la prise prend le suffixe -2, -3… pour rester groupée.
    static func plan(base: URL, session: String, date: Date, groups: [(chans: [Int], name: String)]) -> Plan {
        let dir = folder(base: base, session: session, date: date)
        let root = takeBase(session: session, date: date)
        var suffix = 1
        while true {
            let stem = suffix == 1 ? root : "\(root)-\(suffix)"
            let files = groups.map { g -> (chans: [Int], url: URL, label: String) in
                let name = clean(g.name, fallback: "Piste")
                return (g.chans, dir.appendingPathComponent("\(stem)_\(label(g.chans))_\(name)").appendingPathExtension("wav"),
                        "\(label(g.chans)) \(g.name)")
            }
            if !files.contains(where: { FileManager.default.fileExists(atPath: $0.url.path) }) {
                return Plan(stem: stem, dir: dir, files: files)
            }
            suffix += 1
        }
    }
}
