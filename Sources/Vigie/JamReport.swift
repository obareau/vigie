import Foundation

/// Compte rendu de jam : une page Markdown par session et par jour, posée à
/// côté des prises (`<Session>/<jour>/<Session>_<jour>_compte-rendu.md`).
///
/// Vigie la tient à jour toute seule (nouvelle prise, note, favori, repère,
/// corbeille) ; rien à faire pendant qu'on joue. Ce qu'on écrit soi-même sous
/// « Notes de jam » est conservé d'une régénération à l'autre. AZA la lit (et la
/// recopie dans le vault Obsidian avec la séance), sans jamais l'écrire.
enum JamReport {
    static let notesHeading = "## Notes de jam"
    static let notesPlaceholder = "_Écris ici ce que tu veux garder de la jam : Vigie ne touche pas à cette partie._"

    struct Group: Hashable {
        let session: String   // nom de dossier (nettoyé)
        let day: String       // AAAA-MM-JJ
    }

    static func group(_ e: TakeEntry) -> Group {
        Group(session: Naming.clean(e.session, fallback: "Session"), day: Naming.day(e.date))
    }

    static func fileName(_ g: Group) -> String { "\(g.session)_\(g.day)_compte-rendu.md" }

    /// Le dossier des prises du groupe (celui de la première prise qui a encore ses fichiers).
    static func folder(_ takes: [TakeEntry]) -> URL? {
        for t in takes {
            if let f = t.files.first {
                let dir = URL(fileURLWithPath: f).deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: dir.path) { return dir }
            }
        }
        return nil
    }

    static func url(_ takes: [TakeEntry]) -> URL? {
        guard let first = takes.first, let dir = folder(takes) else { return nil }
        return dir.appendingPathComponent(fileName(group(first)))
    }

    private static let dayTitle: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR"); f.dateFormat = "EEEE d MMMM yyyy"; return f
    }()
    private static let hm: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH'h'mm"; return f
    }()

    static func dur(_ t: Double) -> String { Fmt.dur(t) }

    /// Lien Markdown relatif vers un fichier du même dossier (espaces et accents encodés).
    static func link(_ path: String) -> String {
        // Forme composée (é et non e + accent) : c'est ce qu'attendent Obsidian et la plupart des lecteurs.
        let name = (path as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
        let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        return "[\(name)](\(enc))"
    }

    /// Le texte complet. `notes` : la partie « Notes de jam » à reprendre telle quelle.
    static func markdown(_ takesIn: [TakeEntry], azaTitle: String? = nil, notes: String? = nil) -> String {
        let takes = takesIn.sorted { $0.date < $1.date }
        guard let first = takes.first, let last = takes.last else { return "" }
        let g = group(first)
        let total = takes.reduce(0) { $0 + $1.seconds }
        let stars = takes.filter(\.star).count
        let saturated = takes.filter(\.saturated).count
        let tracks = Array(NSOrderedSet(array: takes.flatMap(\.labels))) as? [String] ?? []
        let aza = takes.compactMap(\.azaSession).first

        var fm = ["---", "vigie: compte-rendu", "session: \(first.session)", "date: \(g.day)",
                  "prises: \(takes.count)", "duree: \"\(dur(total))\"", "favoris: \(stars)"]
        if saturated > 0 { fm.append("saturees: \(saturated)") }
        if let a = aza { fm.append("aza: \(a)") }
        fm.append("---")

        var o = fm.joined(separator: "\n") + "\n\n"
        o += "# \(first.session) — \(dayTitle.string(from: first.date))\n\n"
        var summary = ["**\(takes.count) prise\(takes.count > 1 ? "s" : "")**", dur(total)]
        if stars > 0 { summary.append("★ \(stars)") }
        summary.append(takes.count > 1 ? "de \(hm.string(from: first.date)) à \(hm.string(from: last.date.addingTimeInterval(last.seconds)))"
                                         : "à \(hm.string(from: first.date))")
        o += summary.joined(separator: " · ") + "\n\n"
        if !tracks.isEmpty { o += "Pistes : " + tracks.joined(separator: " · ") + "\n\n" }
        if let a = aza { o += "Séance AZA : " + (azaTitle.map { "\($0) (n° \(a))" } ?? "n° \(a)") + "\n\n" }
        if saturated > 0 { o += "⚠ Saturation dans \(saturated) prise\(saturated > 1 ? "s" : "")\n\n" }
        let favs = takes.filter(\.star)
        if !favs.isEmpty {
            o += "## À reprendre\n\n"
            for t in favs {
                let note = t.note.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                o += "- ★ \(Naming.time(t.date)) (\(dur(t.seconds)))" + (note.isEmpty ? "" : " — \(note)") + "\n"
            }
            o += "\n"
        }

        o += "## Prises\n\n"
        for t in takes {
            var kind: [String] = []
            if t.auto { kind.append("auto") }
            if t.retro { kind.append("gardée") }
            if t.recovered { kind.append("récupérée") }
            o += "### \(t.star ? "★ " : "")\(Naming.time(t.date)) · \(dur(t.seconds))" + (kind.isEmpty ? "" : " · " + kind.joined(separator: ", ")) + "\n\n"
            let note = t.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty { o += note.split(separator: "\n").map { "> " + $0 }.joined(separator: "\n") + "\n\n" }
            if !t.markers.isEmpty {
                o += "- Repères : " + t.markers.sorted().enumerated().map { "◆\($0.offset + 1) \(dur($0.element))" }.joined(separator: " · ") + "\n"
            }
            for (i, f) in t.files.enumerated() {
                let label = i < t.labels.count ? t.labels[i] : (f as NSString).lastPathComponent
                var line = "- \(label)"
                if let db = t.peakDB(i) { line += String(format: " · crête %.1f dBFS", db) }
                if t.clipped.contains(i) { line += " · **SAT**" }
                o += line + " · " + link(f) + "\n"
            }
            if t.saturated {
                o += "- ⚠ Saturé à " + t.clipRanges.map { t.clipRangeText($0, dur) }.joined(separator: ", ") + "\n"
            }
            o += "\n"
        }

        o += notesHeading + "\n\n"
        let kept = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        o += (kept.isEmpty ? notesPlaceholder : kept) + "\n"
        return o
    }

    /// La partie « Notes de jam » d'un compte rendu existant (vide si absente).
    static func existingNotes(_ text: String) -> String {
        guard let r = text.range(of: notesHeading) else { return "" }
        let rest = text[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest == notesPlaceholder ? "" : rest
    }

    /// Écrit (ou met à jour) le compte rendu d'un groupe ; rend son URL.
    /// Rien n'est écrit si le texte n'a pas changé, ni dans un dossier disparu.
    @discardableResult
    static func write(_ takes: [TakeEntry], azaTitle: String? = nil) -> URL? {
        guard !takes.isEmpty, let u = url(takes) else { return nil }
        let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        let text = markdown(takes, azaTitle: azaTitle, notes: existingNotes(old))
        if text == old { return u }
        return (try? text.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }

    /// Met à jour les comptes rendus des groupes donnés (ou de tous).
    static func refresh(_ carnet: [TakeEntry], only groups: Set<Group>? = nil, azaTitle: (Int) -> String? = { _ in nil }) {
        let byGroup = Dictionary(grouping: carnet, by: group)
        for (g, takes) in byGroup where groups == nil || groups!.contains(g) {
            write(takes, azaTitle: takes.compactMap(\.azaSession).first.flatMap(azaTitle))
        }
    }
}
