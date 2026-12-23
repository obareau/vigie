import Foundation

/// Un disque où des prises peuvent vivre : le Mac, un disque branché, un
/// partage réseau. `id` : son point de montage (« / » ou « /Volumes/SSD »).
struct Disk: Identifiable, Equatable {
    let id: String
    var name: String
    var kind: String            // « CE MAC », « EXTERNE », « RÉSEAU »
    var total: Int64 = 0
    var free: Int64 = 0
    var present = true

    var used: Double { total > 0 ? min(1, max(0, 1 - Double(free) / Double(total))) : 0 }
}

enum Disks {
    /// Essais : VIGIE_DISKS=A,B n'affiche que ces volumes (démo et captures).
    private static let only: Set<String>? = Settings.isDemo
        ? ProcessInfo.processInfo.environment["VIGIE_DISKS"].map { Set($0.split(separator: ",").map(String.init)) } : nil

    /// Le disque d'un chemin. Rien n'est lu sur le disque lui-même : ça marche
    /// aussi quand il est débranché.
    static func id(of path: String) -> String {
        let c = path.precomposedStringWithCanonicalMapping.split(separator: "/", omittingEmptySubsequences: true)
        guard c.count >= 2, c[0] == "Volumes" else { return "/" }
        let root = "/Volumes/" + c[1]
        // /Volumes/Macintosh HD est un lien vers « / ».
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: root)) != nil { return "/" }
        return root
    }

    static func name(of id: String) -> String { id == "/" ? "Ce Mac" : (id as NSString).lastPathComponent }

    /// Points de montage présents. Sous /Volumes, un dossier peut rester sans
    /// disque derrière : seule la liste des montages fait foi.
    static func mounted() -> Set<String> {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        return Set(urls.map { $0.path.precomposedStringWithCanonicalMapping }).union(["/"])
    }

    static func isMounted(_ path: String) -> Bool { mounted().contains(id(of: path)) }

    static func free(_ u: URL) -> Int64 {
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // exFAT et réseau ne connaissent que la seconde valeur.
        if let f = v?.volumeAvailableCapacityForImportantUsage, f > 0 { return f }
        return Int64(v?.volumeAvailableCapacity ?? 0)
    }

    /// Les disques où l'on peut écrire, ce Mac d'abord. Peut attendre le
    /// réseau : jamais depuis le fil principal.
    static func list() -> [Disk] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeIsReadOnlyKey, .volumeIsLocalKey, .volumeIsBrowsableKey]
        var out: [Disk] = []
        let home = URL(fileURLWithPath: NSHomeDirectory())
        var mac = Disk(id: "/", name: "Ce Mac", kind: "INTERNE")
        mac.total = Int64((try? home.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity ?? 0)
        mac.free = free(home)
        out.append(mac)
        for u in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? [] {
            let id = u.path.precomposedStringWithCanonicalMapping
            guard id.hasPrefix("/Volumes/"), let v = try? u.resourceValues(forKeys: keys),
                  v.volumeIsReadOnly != true, v.volumeIsBrowsable != false else { continue }
            let name = v.volumeName ?? Disks.name(of: id)
            if let only, !only.contains(name) { continue }
            out.append(Disk(id: id, name: name, kind: v.volumeIsLocal == false ? "RÉSEAU" : "EXTERNE",
                            total: Int64(v.volumeTotalCapacity ?? 0), free: free(u)))
        }
        return [out[0]] + out.dropFirst().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// « 1,4 Go » quelle que soit la langue du Mac, comme le reste de l'app.
    static func bytes(_ n: Int64) -> String {
        let units = [(1e12, "To"), (1e9, "Go"), (1e6, "Mo"), (1e3, "ko")]
        guard let u = units.first(where: { Double(n) >= $0.0 }) else { return "\(n) o" }
        let v = Double(n) / u.0
        return String(format: v < 10 ? "%.1f " : "%.0f ", v).replacingOccurrences(of: ".", with: ",") + u.1
    }
}
