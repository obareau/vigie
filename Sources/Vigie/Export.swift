import AVFoundation
import Foundation

/// Une piste dans le mixage : niveau en dB, panoramique de −1 (gauche) à +1.
struct MixTrack: Hashable {
    var url: URL
    var label: String
    var on = true
    var gainDB = 0.0
    var pan = 0.0
}

enum ExportKind: String, CaseIterable, Identifiable {
    case mix = "MIXAGE STÉRÉO"
    case stems = "PISTES SÉPARÉES"
    var id: String { rawValue }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case wav = "WAV 24 BITS"
    case m4a = "AAC M4A"
    var id: String { rawValue }
    var ext: String { self == .wav ? "wav" : "m4a" }
}

struct ExportJob {
    var entry: TakeEntry
    var kind: ExportKind
    var format: ExportFormat          // pistes séparées : toujours WAV
    var tracks: [MixTrack]
    var start: Double                 // secondes
    var end: Double
    var rangeTag: String              // « R1-R3 », « debut-R2 »… ; vide = toute la prise
    var normalize = false             // mixage : crête à −1 dBFS
}

struct ExportResult {
    var urls: [URL]
    var attenuationDB: Double         // > 0 si le mixage a été baissé pour ne pas saturer
    var seconds: Double
}

/// Rendu hors temps réel, sur une file à part. Les fichiers de la prise ne
/// sont jamais modifiés : tout part dans `<dossier de la prise>/Exports/`.
enum Exporter {
    static let ceiling: Float = 0.891     // −1 dBFS

    static func folder(_ e: TakeEntry) -> URL? {
        e.files.first.map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("Exports", isDirectory: true) }
    }

    static func run(_ job: ExportJob, progress: @escaping (Double) -> Void) throws -> ExportResult {
        guard let dir = folder(job.entry) else { throw VigieError("prise sans fichier") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tracks = job.tracks.filter(\.on)
        guard !tracks.isEmpty else { throw VigieError("aucune piste choisie") }
        let base = job.entry.stem + (job.rangeTag.isEmpty ? "" : "_" + job.rangeTag)
        // Repères compris dans le passage, recalés sur son début.
        let marks = job.entry.markers.filter { $0 > job.start && $0 < job.end }.map { $0 - job.start }
        switch job.kind {
        case .mix:
            let url = unique(dir.appendingPathComponent(base + "_mix").appendingPathExtension(job.format.ext))
            let att = try mix(job, tracks, to: url, progress: progress)
            if job.format == .wav, !marks.isEmpty { Wav.writeCues(url, marks) }
            return ExportResult(urls: [url], attenuationDB: att, seconds: job.end - job.start)
        case .stems:
            var out: [URL] = []
            for (k, t) in tracks.enumerated() {
                let name = t.url.deletingPathExtension().lastPathComponent
                let tail = name.hasPrefix(job.entry.stem) ? String(name.dropFirst(job.entry.stem.count)) : "_" + name
                let url = unique(dir.appendingPathComponent(base + tail).appendingPathExtension("wav"))
                try slice(t.url, job.start, job.end, to: url) { p in progress((Double(k) + p) / Double(tracks.count)) }
                if !marks.isEmpty { Wav.writeCues(url, marks) }
                out.append(url)
            }
            return ExportResult(urls: out, attenuationDB: 0, seconds: job.end - job.start)
        }
    }

    // MARK: Mixage

    private static func mix(_ job: ExportJob, _ tracks: [MixTrack], to url: URL, progress: (Double) -> Void) throws -> Double {
        let files = try tracks.map { try AVAudioFile(forReading: $0.url) }
        let rate = files[0].processingFormat.sampleRate
        let first = AVAudioFramePosition(max(0, job.start) * rate)
        let last = min(AVAudioFramePosition(job.end * rate), files.map(\.length).min() ?? 0)
        guard last > first else { throw VigieError("passage vide") }
        let total = last - first
        let chunk: AVAudioFrameCount = 32768
        let bufs = try files.map { f -> AVAudioPCMBuffer in
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) else { throw VigieError("mémoire") }
            return b
        }
        // Gains gauche/droite par piste : loi d'équilibre, 0 dB au centre
        // (une piste mono centrée sort au même niveau des deux côtés).
        let gains = tracks.map { t -> (Float, Float) in
            let g = Float(pow(10, t.gainDB / 20))
            return (g * Float(min(1, 1 - t.pan)), g * Float(min(1, 1 + t.pan)))
        }
        let L = UnsafeMutablePointer<Float>.allocate(capacity: Int(chunk))
        let R = UnsafeMutablePointer<Float>.allocate(capacity: Int(chunk))
        defer { L.deallocate(); R.deallocate() }

        /// Un bloc de mixage à `pos` ; renvoie le nombre d'images.
        func render(_ pos: AVAudioFramePosition) throws -> Int {
            let n = Int(min(AVAudioFramePosition(chunk), last - pos))
            L.update(repeating: 0, count: n); R.update(repeating: 0, count: n)
            for (i, f) in files.enumerated() {
                f.framePosition = pos
                let b = bufs[i]
                try f.read(into: b, frameCount: AVAudioFrameCount(n))
                guard let d = b.floatChannelData else { continue }
                let m = min(n, Int(b.frameLength))
                let (gl, gr) = gains[i]
                let src0 = d[0], src1 = b.format.channelCount > 1 ? d[1] : d[0]
                for k in 0..<m { L[k] += src0[k] * gl; R[k] += src1[k] * gr }
            }
            return n
        }

        // 1er passage : la crête du mixage, pour ne jamais saturer.
        var peak: Float = 0
        var pos = first
        while pos < last {
            let n = try render(pos)
            for k in 0..<n { peak = max(peak, abs(L[k]), abs(R[k])) }
            pos += AVAudioFramePosition(n)
            progress(0.5 * Double(pos - first) / Double(total))
        }
        var scale: Float = 1
        if job.normalize, peak > 0 { scale = ceiling / peak }
        else if peak > 0.999 { scale = ceiling / peak }

        // 2e passage : écriture.
        let settings: [String: Any] = job.format == .wav
            ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
               AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
               AVLinearPCMIsNonInterleaved: false]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
               AVEncoderBitRateKey: 256_000]
        let part = url.deletingLastPathComponent().appendingPathComponent(".partiel-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: part)
        do {
            let out = try AVAudioFile(forWriting: part, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
                  let ob = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { throw VigieError("mémoire") }
            pos = first
            while pos < last {
                let n = try render(pos)
                let d = ob.floatChannelData!
                for k in 0..<n { d[0][k] = L[k] * scale; d[1][k] = R[k] * scale }
                ob.frameLength = AVAudioFrameCount(n)
                try out.write(from: ob)
                pos += AVAudioFramePosition(n)
                progress(0.5 + 0.5 * Double(pos - first) / Double(total))
            }
        }   // le fichier se ferme ici
        try FileManager.default.moveItem(at: part, to: url)
        return scale < 1 && !job.normalize ? Double(-20 * log10(scale)) : 0
    }

    // MARK: Découpe d'une piste, telle quelle

    private static func slice(_ src: URL, _ start: Double, _ end: Double, to url: URL, progress: (Double) -> Void) throws {
        let f = try AVAudioFile(forReading: src)
        let rate = f.processingFormat.sampleRate
        let first = AVAudioFramePosition(max(0, start) * rate)
        let last = min(AVAudioFramePosition(end * rate), f.length)
        guard last > first else { throw VigieError("passage vide") }
        let ch = f.processingFormat.channelCount
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: ch, AVLinearPCMBitDepthKey: 24,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        let part = url.deletingLastPathComponent().appendingPathComponent(".partiel-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: part)
        do {
            let out = try AVAudioFile(forWriting: part, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk: AVAudioFrameCount = 65536
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: chunk) else { throw VigieError("mémoire") }
            f.framePosition = first
            var pos = first
            while pos < last {
                try f.read(into: b, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(chunk), last - pos)))
                if b.frameLength == 0 { break }
                try out.write(from: b)
                pos += AVAudioFramePosition(b.frameLength)
                progress(Double(pos - first) / Double(last - first))
            }
        }
        try FileManager.default.moveItem(at: part, to: url)
    }

    /// Jamais d'écrasement : -2, -3… si le nom existe déjà.
    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var k = 2
        while true {
            let u = url.deletingLastPathComponent().appendingPathComponent("\(stem)-\(k)").appendingPathExtension(ext)
            if !fm.fileExists(atPath: u.path) { return u }
            k += 1
        }
    }

    /// Bornes proposées : début, chaque repère, fin.
    static func bounds(_ e: TakeEntry) -> [(label: String, tag: String, t: Double)] {
        var b: [(String, String, Double)] = [("DÉBUT", "debut", 0)]
        for (k, t) in e.markers.enumerated() { b.append(("◆\(k + 1)", "R\(k + 1)", t)) }
        b.append(("FIN", "fin", e.seconds))
        return b
    }
}
