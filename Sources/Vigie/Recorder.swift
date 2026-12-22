import Accelerate
import AudioToolbox
import Foundation
import VInputC

/// Une piste mono, ou une paire stéréo écrite dans un seul fichier.
struct TrackGroup { let chans: [Int]; let name: String }

/// Tout ce que la file d'écriture doit savoir pour démarrer une prise seule.
struct RecConfig {
    var auto = false
    var threshold: Float = 0.01      // linéaire
    var stopAfter: Double = 5        // s de silence avant l'arrêt auto
    var preroll: Double = 2          // s gardées avant le déclenchement
    var retroMinutes: Double = 3     // mémoire de rattrapage
    var groups: [TrackGroup] = []
    var base = URL(fileURLWithPath: NSHomeDirectory() + "/Music/Vigie")
    var session = "Session"
}

struct TakeInfo {
    let id = UUID()
    let date: Date
    let session: String
    let stem: String
    let files: [URL]
    let labels: [String]
    let auto: Bool
    var retro = false
}

struct TakeResult {
    let info: TakeInfo
    let frames: Int64
    let rate: Double
    let overview: [UInt8]
    var markers: [Double] = []
    var peaks: [Float] = []         // crête par fichier (linéaire, 1 = 0 dBFS)
    var clips: [Int] = []           // blocs saturés par fichier
    var clipTimes: [Double] = []    // instants de saturation (s), à 1 s d'écart au moins
}

enum RecEvent {
    case started(TakeInfo)
    case ended(TakeResult)
    case marker(Double)
    case error(String)
}

/// Vide le tampon circulaire toutes les 10 ms sur sa propre file. Hors prise,
/// l'audio passe dans le pré-roll et sert à la détection de seuil ; en prise,
/// il est écrit (WAV 24 bits) et résumé en crêtes de 50 ms pour l'onde.
/// Toutes les pistes d'une prise sont tirées des mêmes blocs : elles
/// commencent au même échantillon.
final class Recorder {
    let input = AudioInput()
    /// Toujours appelé sur la file principale.
    var onEvent: ((RecEvent) -> Void)?
    static let maxPreroll = 5.0
    static let blockSeconds = 0.05

    private let queue = DispatchQueue(label: "vigie.writer", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private let chunk = 8192
    private var scratch: [UnsafeMutablePointer<Float>] = []
    private var scratchPtrs: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>?

    // File d'écriture uniquement.
    private var config = RecConfig()
    private var armed: [Int] = []
    private var preroll: PreRoll?
    private var outs: [Out] = []
    private var current: TakeInfo?
    private var written: Int64 = 0
    private var markers: [Double] = []
    private var silent = 0
    private var cooldown = false
    private var failed = false
    private var blockFrames = 2400
    private struct Acc { var peak: Float = 0; var fill = 0 }
    private var recentAcc = Acc(), takeAcc = Acc()
    /// Au-delà, l'échantillon est considéré comme écrêté (−0,02 dBFS).
    static let clipLevel: Float = 0.998
    private var takePeak: [Float] = []
    private var takeClips: [Int] = []
    private var clipTimes: [Double] = []
    private var lastClip: Int64 = -1

    // Partagé avec la file principale, sous verrou.
    private let lock = NSLock()
    private var takeWave: [Float] = []
    private var recentRing = [Float](repeating: 0, count: 200)   // 10 s
    private var recentPos = 0
    private var retroSeconds: Double = 0
    private var clipLive: Set<Int> = []                          // fichiers saturés dans la prise en cours

    var channels: Int { input.channels }
    var sampleRate: Double { input.sampleRate }
    var isOpen: Bool { input.ctx != nil }

    // MARK: Ouverture

    func open(_ deviceID: AudioDeviceID) throws {
        close()
        try input.start(deviceID: deviceID)
        let n = input.channels
        scratch = (0..<n).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
            p.initialize(repeating: 0, count: chunk)
            return p
        }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: n)
        for i in 0..<n { ptrs[i] = scratch[i] }
        scratchPtrs = ptrs
        let rate = input.sampleRate
        queue.sync {
            preroll = PreRoll(channels: n, capacity: memoryFrames(config, rate: rate))
            blockFrames = max(1, Int(rate * Self.blockSeconds))
            armed = config.groups.flatMap(\.chans).filter { $0 < n }
            recentAcc = Acc(); takeAcc = Acc()
            silent = 0; cooldown = false
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.drain() }
        t.resume()
        timer = t
    }

    /// Ferme l'entrée ; renvoie la prise en cours, terminée proprement.
    @discardableResult
    func close() -> TakeResult? {
        let r = finish()
        queue.sync {
            timer?.cancel()
            timer = nil
            preroll = nil
        }
        input.stop()
        scratch.forEach { $0.deallocate() }
        scratch = []
        scratchPtrs?.deallocate()
        scratchPtrs = nil
        return r
    }

    func configure(_ c: RecConfig) {
        queue.sync {
            if !c.auto { cooldown = false }
            config = c
            armed = c.groups.flatMap(\.chans).filter { $0 < scratch.count }
            // Changer la durée de rattrapage refait la mémoire (et la vide).
            if let pr = preroll, pr.capacity != memoryFrames(c, rate: sampleRate) {
                preroll = PreRoll(channels: pr.channels, capacity: memoryFrames(c, rate: sampleRate))
            }
        }
    }

    private func memoryFrames(_ c: RecConfig, rate: Double) -> Int {
        Int(rate * max(Self.maxPreroll, c.retroMinutes * 60)) + chunk
    }

    /// Octets de RAM que prend la mémoire de rattrapage, pleine.
    static func memoryBytes(channels: Int, rate: Double, minutes: Double) -> Double {
        Double(channels) * rate * max(maxPreroll, minutes * 60) * 4
    }

    // MARK: Commandes

    func startManual() {
        queue.async { self.drain(); self.begin(Date(), auto: false, extra: 0) }
    }

    func stopManual() {
        queue.async {
            self.drain()
            if let r = self.end() {
                // En mode auto, on attend un silence avant de réarmer :
                // sinon le son en cours relancerait aussitôt une prise.
                self.cooldown = self.config.auto
                self.silent = 0
                self.post(.ended(r))
            }
        }
    }

    /// Pose un repère à l'instant présent de la prise en cours.
    func addMarker() {
        queue.async {
            self.drain()
            guard self.current != nil, self.sampleRate > 0 else { return }
            let t = Double(self.written) / self.sampleRate
            self.markers.append(t)
            self.post(.marker(t))
        }
    }

    /// Rattrapage : écrit ce que la mémoire contient (depuis la fin de la
    /// dernière prise, au plus N minutes) comme une prise, sans le silence du
    /// début. Sans effet pendant une prise.
    func keepRecent() {
        queue.async { self.drain(); self.retro() }
    }

    /// Fichiers de la prise en cours qui ont saturé (lus par l'interface).
    var clippedNow: Set<Int> {
        lock.lock(); defer { lock.unlock() }
        return clipLive
    }

    /// Secondes disponibles pour le rattrapage (lues par l'interface).
    var retroAvailable: Double {
        lock.lock(); defer { lock.unlock() }
        return retroSeconds
    }

    /// Termine la prise en cours tout de suite (fermeture, changement d'entrée).
    @discardableResult
    func finish() -> TakeResult? {
        queue.sync { drain(); return end() }
    }

    /// Pour les essais et les captures : injecte `seconds` de notes pincées
    /// (gamme pentatonique, rythme propre à chaque canal) dans le moteur,
    /// comme si elles arrivaient de l'interface.
    func injectTone(seconds: Double, amplitude: Float) {
        queue.async {
            let n = 480
            let rate = Float(self.sampleRate)
            let total = Int(seconds * self.sampleRate)
            let notes: [Float] = [110, 130.8, 146.8, 164.8, 196, 220, 261.6, 293.7]
            let bufs = (0..<self.channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: n) }
            let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: self.channels)
            for (i, b) in bufs.enumerated() { ptrs[i] = b }
            var frame = 0
            while frame < total {
                for (c, b) in bufs.enumerated() {
                    let step = 0.125 * Float(1 + c % 4)                 // durée d'une note, s
                    let gain = amplitude / (1 + Float(c / 2) * 0.35)
                    for k in 0..<n {
                        let t = Float(frame + k) / rate
                        let idx = Int(t / step)
                        let local = t - Float(idx) * step
                        let f = notes[(idx * (3 + c) + c) % notes.count] * (c % 2 == 0 ? 1 : 1.005)
                        let env = exp(-local * (4 + Float(c % 3) * 3)) * min(1, local * 200)
                        let swell = 0.6 + 0.4 * sin(t * 0.9 + Float(c))
                        b[k] = gain * env * swell * sin(2 * .pi * f * t)
                    }
                }
                self.process(ptrs, n)
                frame += n
            }
            bufs.forEach { $0.deallocate() }
            ptrs.deallocate()
        }
    }

    // MARK: Lecture par l'interface

    func takePeaks() -> [Float] {
        guard let c = input.ctx, channels > 0 else { return [] }
        var out = [Float](repeating: 0, count: channels)
        out.withUnsafeMutableBufferPointer { vinput_take_peaks(c, $0.baseAddress, UInt32(channels)) }
        if demoTone != nil {
            lock.lock()
            for i in out.indices where i < demoPeaks.count { out[i] = max(out[i], demoPeaks[i]); demoPeaks[i] = 0 }
            lock.unlock()
        }
        return out
    }

    var droppedFrames: UInt64 { input.ctx.map { vinput_dropped($0) } ?? 0 }

    /// Crêtes de 50 ms de la prise en cours à partir de l'indice `i`.
    func waveSince(_ i: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return i < takeWave.count ? Array(takeWave[i...]) : []
    }

    /// Les 10 dernières secondes des pistes armées, de la plus ancienne à la plus récente.
    func recent() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return Array(recentRing[recentPos...] + recentRing[..<recentPos])
    }

    // MARK: File d'écriture

    private func post(_ e: RecEvent) {
        let cb = onEvent
        DispatchQueue.main.async { cb?(e) }
    }

    private func drain() {
        guard let ctx = input.ctx, let ptrs = scratchPtrs else { return }
        while true {
            let n = Int(vinput_read(ctx, ptrs, UInt32(chunk)))
            if n == 0 { break }
            if let d = demoTone { addDemo(d, ptrs, n) }
            process(ptrs, n)
        }
    }

    /// Démo : `on` secondes de notes puis `off` de silence, en boucle, ajoutées à
    /// l'entrée en temps réel. Les vumètres bougent donc comme avec un vrai synthé.
    struct DemoTone { var on: Double; var off: Double; var gain: Float }
    var demoTone: DemoTone?
    private var demoFrame = 0
    private var demoPeaks: [Float] = []

    private func addDemo(_ d: DemoTone, _ ptrs: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) {
        let notes: [Double] = [110, 130.8, 146.8, 164.8, 196, 220, 261.6, 293.7]
        var peaks = [Float](repeating: 0, count: channels)
        for c in 0..<channels {
            guard let b = ptrs[c] else { continue }
            let step = 0.25 * Double(1 + c % 4)
            for k in 0..<n {
                let t = Double(demoFrame + k) / sampleRate, inLoop = t.truncatingRemainder(dividingBy: d.on + d.off)
                guard inLoop < d.on else { continue }
                let i = Int(t / step), local = t - Double(i) * step
                let f = notes[(i * (3 + c) + c) % notes.count]
                let env = exp(-local * (4 + Double(c % 3) * 3)) * min(1, local * 200) * (0.6 + 0.4 * sin(t * 0.9 + Double(c)))
                let v = d.gain / (1 + Float(c / 2) * 0.35) * Float(env * sin(2 * .pi * f * t))
                b[k] += v
                peaks[c] = max(peaks[c], abs(v))
            }
        }
        demoFrame += n
        lock.lock()
        if demoPeaks.count != channels { demoPeaks = peaks } else { for c in 0..<channels { demoPeaks[c] = max(demoPeaks[c], peaks[c]) } }
        lock.unlock()
    }

    private func process(_ ptrs: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) {
        let peak = armedPeak(ptrs, n)
        let thr = config.threshold
        let stopFrames = Int(config.stopAfter * sampleRate)
        accumulate(ptrs, n, &recentAcc) { v in
            lock.lock(); recentRing[recentPos] = v; recentPos = (recentPos + 1) % recentRing.count; lock.unlock()
        }
        if current == nil {
            preroll?.write(ptrs, n)
            publishRetro()
            if cooldown {
                if peak < thr { silent += n; if silent >= stopFrames { cooldown = false; silent = 0 } } else { silent = 0 }
            } else if config.auto && !armed.isEmpty && peak >= thr {
                begin(Date(), auto: true, extra: n)
            }
        } else {
            write(ptrs, n)
            accumulate(ptrs, n, &takeAcc) { appendTake($0) }
            if current?.auto == true {
                if peak >= thr { silent = 0 } else {
                    silent += n
                    if silent >= stopFrames, let r = end() { post(.ended(r)) }
                }
            }
        }
    }

    /// Ouvre les fichiers d'une prise ; nil (et une erreur) si impossible.
    private func openTake(_ date: Date, auto: Bool, retro: Bool) -> TakeInfo? {
        guard current == nil, isOpen else { return nil }
        let groups = config.groups.filter { $0.chans.allSatisfy { $0 < scratch.count } }
        guard !groups.isEmpty else { post(.error("Aucune piste armée.")); return nil }
        let plan = Naming.plan(base: config.base, session: config.session, date: date,
                               groups: groups.map { ($0.chans, $0.name) })
        var made: [Out] = []
        do {
            try FileManager.default.createDirectory(at: plan.dir, withIntermediateDirectories: true)
            for f in plan.files { made.append(try Out(url: f.url, chans: f.chans, rate: sampleRate)) }
        } catch {
            made.forEach { $0.close() }
            if auto { config.auto = false }
            post(.error("Enregistrement impossible : \(error.localizedDescription)"))
            return nil
        }
        outs = made
        written = 0; silent = 0; failed = false; cooldown = false
        lock.lock(); takeWave = []; clipLive = []; lock.unlock()
        takeAcc = Acc()
        takePeak = Array(repeating: 0, count: made.count)
        takeClips = Array(repeating: 0, count: made.count)
        clipTimes = []; lastClip = -1
        markers = []
        var info = TakeInfo(date: date, session: config.session, stem: plan.stem,
                            files: plan.files.map(\.url), labels: plan.files.map(\.label), auto: auto)
        info.retro = retro
        current = info
        return info
    }

    private func begin(_ date: Date, auto: Bool, extra: Int) {
        guard let info = openTake(date, auto: auto, retro: false) else { return }
        if let pr = preroll {
            let m = max(Int(config.preroll * sampleRate), extra)
            pr.segments(last: m) { src, k in
                write(src, k)
                accumulate(src, k, &takeAcc) { appendTake($0) }
            }
            pr.clear()
            publishRetro()
        }
        post(.started(info))
    }

    private func retro() {
        guard current == nil else { return }
        guard let pr = preroll, pr.count > Int(sampleRate * 0.5) else { post(.error("Rien à garder : rien joué depuis la dernière prise.")); return }
        // Premier bloc au-dessus du seuil, moins le pré-roll : on ne garde pas
        // de longues minutes de silence. Rien au-dessus : rien à garder.
        var firstLoud: Int?
        var offset = 0
        pr.segments(last: pr.count) { src, k in
            guard firstLoud == nil else { return }
            var p = 0
            while p < k {
                let seg = min(blockFrames, k - p)
                var m: Float = 0
                for ch in armed { if let c = src[ch] { var v: Float = 0; vDSP_maxmgv(c + p, 1, &v, vDSP_Length(seg)); m = max(m, v) } }
                if m >= config.threshold { firstLoud = offset + p; return }
                p += seg
            }
            offset += k
        }
        guard let loud = firstLoud else {
            post(.error("Rien à garder : rien n'a dépassé le seuil (\(Int(20 * log10(config.threshold))) dB) depuis la dernière prise."))
            return
        }
        let skip = max(0, loud - Int(config.preroll * sampleRate))
        let frames = pr.count - skip
        let date = Date().addingTimeInterval(-Double(frames) / sampleRate)
        guard let _ = openTake(date, auto: false, retro: true) else { return }
        pr.segments(last: pr.count, skip: skip) { src, k in
            write(src, k)
            accumulate(src, k, &takeAcc) { appendTake($0) }
        }
        pr.clear()
        publishRetro()
        if let r = end() { post(.ended(r)) }
    }

    private func publishRetro() {
        let s = Double(preroll?.count ?? 0) / max(1, sampleRate)
        lock.lock(); retroSeconds = s; lock.unlock()
    }

    private func end() -> TakeResult? {
        guard let info = current else { return nil }
        if takeAcc.fill > 0 { appendTake(takeAcc.peak); takeAcc = Acc() }
        outs.forEach { $0.close() }
        outs = []
        current = nil
        // Repères écrits dans chaque WAV, une fois les fichiers fermés.
        if !markers.isEmpty { info.files.forEach { Wav.writeCues($0, markers) } }
        lock.lock(); let wave = takeWave; lock.unlock()
        var r = TakeResult(info: info, frames: written, rate: sampleRate, overview: Self.overview(wave))
        r.markers = markers
        r.peaks = takePeak; r.clips = takeClips; r.clipTimes = clipTimes
        markers = []
        lock.lock(); clipLive = []; lock.unlock()
        return r
    }

    private func appendTake(_ v: Float) { lock.lock(); takeWave.append(v); lock.unlock() }

    private func armedPeak(_ src: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) -> Float {
        var peak: Float = 0
        for ch in armed {
            guard let p = src[ch] else { continue }
            var m: Float = 0
            vDSP_maxmgv(p, 1, &m, vDSP_Length(n))
            peak = max(peak, m)
        }
        return peak
    }

    private func accumulate(_ src: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int,
                            _ acc: inout Acc, _ emit: (Float) -> Void) {
        var pos = 0
        while pos < n {
            let seg = min(blockFrames - acc.fill, n - pos)
            for ch in armed {
                guard let p = src[ch] else { continue }
                var m: Float = 0
                vDSP_maxmgv(p + pos, 1, &m, vDSP_Length(seg))
                acc.peak = max(acc.peak, m)
            }
            acc.fill += seg
            pos += seg
            if acc.fill >= blockFrames { emit(acc.peak); acc = Acc() }
        }
    }

    private func write(_ src: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) {
        guard !failed, n > 0 else { return }
        for o in outs {
            for (k, ch) in o.chans.enumerated() {
                o.abl[k].mNumberChannels = 1
                o.abl[k].mDataByteSize = UInt32(n * 4)
                o.abl[k].mData = UnsafeMutableRawPointer(src[ch])
            }
            let err = ExtAudioFileWrite(o.ref, UInt32(n), o.abl.unsafeMutablePointer)
            if err != noErr {
                failed = true
                post(.error("Écriture impossible (erreur \(err)) : disque plein ou retiré ?"))
                return
            }
        }
        measure(src, n)
        written += Int64(n)
    }

    /// Crête et saturation de ce qui vient d'être écrit, fichier par fichier.
    private func measure(_ src: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) {
        var hit = false
        for (i, o) in outs.enumerated() where i < takePeak.count {
            var m: Float = 0
            for ch in o.chans { if let p = src[ch] { var v: Float = 0; vDSP_maxmgv(p, 1, &v, vDSP_Length(n)); m = max(m, v) } }
            takePeak[i] = max(takePeak[i], m)
            if m >= Self.clipLevel {
                takeClips[i] += 1
                hit = true
                lock.lock(); clipLive.insert(i); lock.unlock()
            }
        }
        if hit, lastClip < 0 || written - lastClip >= Int64(sampleRate), clipTimes.count < 100 {
            clipTimes.append(Double(written) / sampleRate)
            lastClip = written
        }
    }

    /// Résumé de 600 colonnes, en dB ramenés à 0…255, pour la liste du carnet.
    static func overview(_ wave: [Float]) -> [UInt8] {
        guard !wave.isEmpty else { return [] }
        let bins = min(600, wave.count)
        return (0..<bins).map { b in
            let lo = b * wave.count / bins, hi = max(lo + 1, (b + 1) * wave.count / bins)
            return UInt8(Wave.level(wave[lo..<hi].max() ?? 0) * 255)
        }
    }
}

/// Un fichier WAV 24 bits ouvert : mono, ou stéréo pour une paire.
final class Out {
    let ref: ExtAudioFileRef
    let chans: [Int]
    let abl: UnsafeMutableAudioBufferListPointer
    private var closed = false

    init(url: URL, chans: [Int], rate: Double) throws {
        let n = UInt32(chans.count)
        var fileFmt = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 3 * n, mFramesPerPacket: 1, mBytesPerFrame: 3 * n,
            mChannelsPerFrame: n, mBitsPerChannel: 24, mReserved: 0)
        var made: ExtAudioFileRef?
        try check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileWAVEType, &fileFmt, nil,
                                            AudioFileFlags.eraseFile.rawValue, &made),
                  "création de \(url.lastPathComponent)")
        guard let made else { throw VigieError("fichier non créé") }
        var client = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: n, mBitsPerChannel: 32, mReserved: 0)
        let st = ExtAudioFileSetProperty(made, kExtAudioFileProperty_ClientDataFormat,
                                         UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client)
        if st != noErr { ExtAudioFileDispose(made); try check(st, "format d'écriture") }
        ref = made
        self.chans = chans
        abl = AudioBufferList.allocate(maximumBuffers: chans.count)
    }

    func close() {
        guard !closed else { return }
        closed = true
        ExtAudioFileDispose(ref)
        free(abl.unsafeMutablePointer)
    }
}

/// Échelle visuelle des ondes : dB, de −60 (rien) à 0 (plein).
enum Wave {
    static func level(_ linear: Float) -> Float {
        guard linear > 0 else { return 0 }
        return max(0, min(1, (20 * log10(linear) + 60) / 60))
    }
}
