import AVFoundation
import Foundation

/// Archivage FLAC : les WAV d'une prise deviennent des FLAC, sans perte.
///
/// Mesuré sur des prises réelles (2026-12-13) : une piste jouée tombe à ~63 %
/// de son WAV, une entrée armée mais muette (souffle seul) à ~30 %. Live,
/// Vigie, AZA et le Finder lisent le FLAC. L'enregistrement, lui, reste en
/// WAV : la réparation après plantage repose sur les en-têtes RIFF.
///
/// Sûreté : chaque FLAC est relu et comparé au WAV échantillon par
/// échantillon avant que le WAV parte à la corbeille (jamais d'effacement).
/// Au moindre écart, les FLAC de la prise sont retirés et les WAV restent.
/// Les repères vivent dans le carnet et la fiche, pas dans le FLAC.
enum Archive {
    static let defaultDays = 30

    static func isArchived(_ e: TakeEntry) -> Bool {
        !e.files.isEmpty && e.files.allSatisfy { $0.lowercased().hasSuffix(".flac") }
    }

    static func canArchive(_ e: TakeEntry) -> Bool {
        !e.files.isEmpty && e.files.contains { $0.lowercased().hasSuffix(".wav") }
    }

    /// Prises proposées par ARCHIVER : plus vieilles que `days`, hors favoris.
    static func eligible(_ e: TakeEntry, days: Int, now: Date = Date()) -> Bool {
        canArchive(e) && !e.star && now.timeIntervalSince(e.date) >= Double(days) * 86_400
    }

    struct Result { var files: [String]; var saved: Int64 }

    /// Convertit les WAV de la prise ; renvoie les nouveaux chemins et la place gagnée.
    static func run(_ e: TakeEntry) throws -> Result {
        let fm = FileManager.default
        var made: [URL] = []          // FLAC créés, à retirer en cas d'échec
        var out: [String] = []
        var wavs: [URL] = []
        var saved: Int64 = 0
        do {
            for path in e.files {
                let src = URL(fileURLWithPath: path)
                guard src.pathExtension.lowercased() == "wav" else { out.append(path); continue }
                guard fm.fileExists(atPath: src.path) else { throw VigieError("fichier introuvable : \(src.lastPathComponent)") }
                let dest = src.deletingPathExtension().appendingPathExtension("flac")
                if fm.fileExists(atPath: dest.path) { throw VigieError("\(dest.lastPathComponent) existe déjà") }
                let part = src.deletingLastPathComponent().appendingPathComponent(".partiel-" + dest.lastPathComponent)
                try? fm.removeItem(at: part)
                try encode(src, to: part)
                try verify(src, part)
                try fm.moveItem(at: part, to: dest)
                made.append(dest)
                wavs.append(src)
                out.append(dest.path)
                saved += size(src) - size(dest)
            }
        } catch {
            made.forEach { try? fm.removeItem(at: $0) }
            throw error
        }
        // Tout est vérifié : les WAV vont à la corbeille (récupérables).
        for w in wavs { try? fm.trashItem(at: w, resultingItemURL: nil) }
        return Result(files: out, saved: saved)
    }

    /// L'encodeur FLAC du système (Core Audio), qui garde les 24 bits.
    static func encode(_ src: URL, to dest: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = ["-f", "flac", "-d", "flac", src.path, dest.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: dest.path) else {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            try? FileManager.default.removeItem(at: dest)
            throw VigieError("encodage FLAC impossible (\(src.lastPathComponent)) \(msg.prefix(120))")
        }
    }

    /// Relit les deux fichiers et compare chaque échantillon. 24 bits tiennent
    /// exactement dans un Float32 : l'égalité doit être stricte.
    static func verify(_ a: URL, _ b: URL) throws {
        let fa = try AVAudioFile(forReading: a)
        let fb = try AVAudioFile(forReading: b)
        guard fa.length == fb.length,
              fa.processingFormat.channelCount == fb.processingFormat.channelCount,
              fa.processingFormat.sampleRate == fb.processingFormat.sampleRate else {
            throw VigieError("le FLAC de \(a.lastPathComponent) ne correspond pas (durée ou canaux)")
        }
        let n: AVAudioFrameCount = 65_536
        guard let ba = AVAudioPCMBuffer(pcmFormat: fa.processingFormat, frameCapacity: n),
              let bb = AVAudioPCMBuffer(pcmFormat: fb.processingFormat, frameCapacity: n) else { throw VigieError("mémoire") }
        let chans = Int(fa.processingFormat.channelCount)
        while fa.framePosition < fa.length {
            try fa.read(into: ba, frameCount: n)
            try fb.read(into: bb, frameCount: n)
            guard ba.frameLength == bb.frameLength, ba.frameLength > 0,
                  let ca = ba.floatChannelData, let cb = bb.floatChannelData else {
                throw VigieError("le FLAC de \(a.lastPathComponent) est plus court")
            }
            let bytes = Int(ba.frameLength) * MemoryLayout<Float>.size
            for c in 0..<chans where memcmp(ca[c], cb[c], bytes) != 0 {
                throw VigieError("le FLAC de \(a.lastPathComponent) diffère du WAV")
            }
        }
    }

    static func size(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
