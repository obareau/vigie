import Foundation

/// Lien avec AZA (journal de sessions, github.com/obareau/aza-sessions).
/// Vigie LIT le fichier d'AZA et n'y écrit jamais : il est synchronisé par
/// iCloud Drive, et deux apps qui écrivent dans le même fichier finissent
/// par s'écraser. Le lien passe par le nom : le « nom de prise » d'une
/// session AZA (MFSBX_1) devient le nom de session Vigie, et la fiche de
/// chaque prise retient l'identifiant de la session AZA.
struct AZASession: Decodable, Identifiable, Hashable {
    var id: Int
    var title = ""
    var date = ""            // « AAAA-MM-JJ »
    var audioFile = ""       // nom de prise (ou chemin d'un fichier, dans les vieilles sessions)

    enum CodingKeys: String, CodingKey { case id, title, date, audioFile }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = ((try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil) ?? ""
        date = ((try? c.decodeIfPresent(String.self, forKey: .date)) ?? nil) ?? ""
        audioFile = ((try? c.decodeIfPresent(String.self, forKey: .audioFile)) ?? nil) ?? ""
    }

    /// Le nom à donner à la session Vigie : le nom de prise s'il y en a un
    /// (sans chemin), sinon le titre, sinon « AZA-12 ».
    var vigieName: String {
        let take = audioFile.trimmingCharacters(in: .whitespaces)
        if !take.isEmpty, !take.contains("/") { return take }
        let t = title.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "AZA-\(id)" : t
    }

    var label: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        return vigieName + (t.isEmpty || t == vigieName ? "" : " — " + t)
    }
}

private struct AZAFile: Decodable {
    var sessions: [AZASession]
    enum CodingKeys: String, CodingKey { case sessions }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        // Une session illisible ne doit pas cacher les autres.
        let raw = (try? c.decode([Failable].self, forKey: .sessions)) ?? []
        sessions = raw.compactMap(\.value)
    }
    private struct Failable: Decodable {
        var value: AZASession?
        init(from d: Decoder) throws { value = try? AZASession(from: d) }
    }
}

enum AZALink {
    static let bundleID = "com.robotariis.aza-sessions"

    /// Le fichier de données d'AZA : la préférence `dataFile` d'AZA (iCloud
    /// Drive chez Olivier), sinon l'emplacement par défaut.
    static var dataURL: URL {
        // Essais : VIGIE_AZA_FILE=<fichier> lit un autre fichier AZA (démo).
        if let p = ProcessInfo.processInfo.environment["VIGIE_AZA_FILE"], !p.isEmpty {
            return URL(fileURLWithPath: p)
        }
        if let p = UserDefaults(suiteName: bundleID)?.string(forKey: "dataFile"), !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return URL(fileURLWithPath: NSHomeDirectory() + "/Documents/AZA Sessions/aza-sessions.json")
    }

    /// Sessions AZA du jour et des `days` derniers jours, les plus récentes
    /// d'abord. nil si AZA n'est pas là (ou si son fichier n'est pas encore
    /// descendu d'iCloud).
    static func recent(days: Int = 7, now: Date = Date()) -> [AZASession]? {
        guard let data = try? Data(contentsOf: dataURL),
              let file = try? JSONDecoder().decode(AZAFile.self, from: data) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let oldest = f.string(from: Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now)
        return file.sessions
            .filter { String($0.date.prefix(10)) >= oldest }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
            .prefix(12).map { $0 }
    }

    static func today(_ now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }
}
