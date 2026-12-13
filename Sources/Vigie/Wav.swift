import Foundation

/// Lecture et retouche des en-têtes RIFF/WAV, sans toucher à l'audio.
///  · repair : après un plantage, l'en-tête annonce 0 octet de données
///    alors que l'audio est bien sur le disque ; on recale les tailles.
///  · writeCues : repères (chunks « cue » + « LIST/adtl ») en fin de fichier,
///    lus par Reaper, Audacity, iZotope, Wavelab…
enum Wav {
    struct Info {
        var channels = 0
        var rate = 0
        var blockAlign = 0
        var dataStart = 0
        var dataSize = 0
        var fileSize = 0
        var chunks: [(id: String, offset: Int, size: Int, listType: String?)] = []
        var frames: Int { blockAlign > 0 ? dataSize / blockAlign : 0 }
    }

    private static func u32(_ d: Data, _ o: Int) -> Int {
        Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 | Int(d[d.startIndex + o + 2]) << 16 | Int(d[d.startIndex + o + 3]) << 24
    }
    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    private static func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { Data($0) } }

    /// Lit la structure. `trustData` faux : un bloc « data » incohérent court jusqu'à la fin du fichier.
    static func info(_ h: FileHandle) throws -> Info? {
        var inf = Info()
        inf.fileSize = Int(try h.seekToEnd())
        try h.seek(toOffset: 0)
        guard let head = try h.read(upToCount: 12), head.count == 12,
              String(data: head[0..<4], encoding: .ascii) == "RIFF",
              String(data: head[8..<12], encoding: .ascii) == "WAVE" else { return nil }
        var off = 12
        while off + 8 <= inf.fileSize {
            try h.seek(toOffset: UInt64(off))
            guard let ch = try h.read(upToCount: 8), ch.count == 8 else { break }
            let id = String(data: ch[0..<4], encoding: .ascii) ?? "????"
            var size = u32(ch, 4)
            var listType: String?
            if id == "fmt ", let f = try h.read(upToCount: 16), f.count == 16 {
                inf.channels = u16(f, 2)
                inf.rate = u32(f, 4)
                inf.blockAlign = u16(f, 12)
            }
            if id == "LIST", let t = try h.read(upToCount: 4), t.count == 4 {
                listType = String(data: t, encoding: .ascii)
            }
            if id == "data" {
                inf.dataStart = off + 8
                // En-tête jamais finalisé : taille nulle ou au-delà du fichier.
                if size == 0 || inf.dataStart + size > inf.fileSize { size = inf.fileSize - inf.dataStart }
                inf.dataSize = size
            }
            inf.chunks.append((id, off, size, listType))
            off += 8 + size + (size & 1)
        }
        return inf.dataStart > 0 ? inf : nil
    }

    static func info(_ url: URL) -> Info? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        return try? info(h)
    }

    /// Recale les tailles d'un WAV interrompu. Renvoie la durée en secondes
    /// (nil si ce n'est pas un WAV exploitable). Sans effet sur un fichier sain.
    @discardableResult
    static func repair(_ url: URL) -> Double? {
        guard let h = try? FileHandle(forUpdating: url) else { return nil }
        defer { try? h.close() }
        guard let inf = try? info(h), inf.blockAlign > 0, inf.rate > 0 else { return nil }
        let frames = inf.dataSize / inf.blockAlign
        let dataSize = frames * inf.blockAlign
        let dataIsLast = inf.chunks.last?.id == "data"
        do {
            if dataIsLast {
                // Un échantillon coupé en deux au plantage est retiré.
                let end = inf.dataStart + dataSize
                if end < inf.fileSize { try h.truncate(atOffset: UInt64(end)) }
                try h.seek(toOffset: UInt64(inf.dataStart - 4)); try h.write(contentsOf: le32(dataSize))
                var total = end
                if dataSize & 1 == 1 { try h.seek(toOffset: UInt64(end)); try h.write(contentsOf: Data([0])); total += 1 }
                try h.seek(toOffset: 4); try h.write(contentsOf: le32(total - 8))
            }
            try h.synchronize()
        } catch { return nil }
        return Double(frames) / Double(inf.rate)
    }

    /// Remplace les repères du fichier par `markers` (secondes). Liste vide : les retire.
    static func writeCues(_ url: URL, _ markers: [Double]) {
        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        guard let inf = try? info(h), inf.rate > 0 else { return }
        // Nos repères sont toujours en queue : on coupe à partir du premier
        // bloc « cue »/« LIST adtl » qui n'est suivi que de blocs du même genre.
        var cut = inf.fileSize
        for c in inf.chunks.reversed() {
            if c.id == "cue " || (c.id == "LIST" && c.listType == "adtl") { cut = c.offset } else { break }
        }
        if let data = inf.chunks.first(where: { $0.id == "data" }) {
            cut = max(cut, min(inf.fileSize, data.offset + 8 + data.size + (data.size & 1)))
        }
        var tail = Data()
        if cut & 1 == 1 { tail.append(0) }
        let frames = markers.sorted().map { max(0, min(inf.frames, Int($0 * Double(inf.rate)))) }
        if !frames.isEmpty {
            var cue = Data("cue ".utf8) + le32(4 + 24 * frames.count) + le32(frames.count)
            for (k, f) in frames.enumerated() {
                cue += le32(k + 1) + le32(f) + Data("data".utf8) + le32(0) + le32(0) + le32(f)
            }
            var adtl = Data("adtl".utf8)
            for k in frames.indices {
                var text = Data("Repère \(k + 1)".utf8); text.append(0)
                adtl += Data("labl".utf8) + le32(4 + text.count) + le32(k + 1) + text
                if text.count & 1 == 1 { adtl.append(0) }
            }
            tail += cue + Data("LIST".utf8) + le32(adtl.count) + adtl
        }
        do {
            try h.truncate(atOffset: UInt64(cut))
            try h.seek(toOffset: UInt64(cut))
            try h.write(contentsOf: tail)
            try h.seek(toOffset: 4)
            try h.write(contentsOf: le32(cut + tail.count - 8))
            try h.synchronize()
        } catch {}
    }

    /// Repères présents dans le fichier, en secondes.
    static func readCues(_ url: URL) -> [Double] {
        guard let inf = info(url), inf.rate > 0, let c = inf.chunks.first(where: { $0.id == "cue " }),
              let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: UInt64(c.offset + 8))) != nil, let d = try? h.read(upToCount: c.size), d.count >= 4 else { return [] }
        let n = u32(d, 0)
        return (0..<n).compactMap { k in
            let o = 4 + k * 24
            return o + 24 <= d.count ? Double(u32(d, o + 20)) / Double(inf.rate) : nil
        }
    }
}
