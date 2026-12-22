import Accelerate
import AVFoundation
import AudioToolbox
import Foundation

/// Lecture de contrôle d'une prise : toutes ses pistes en même temps,
/// avec mute/solo par piste, recherche, et sortie au choix.
final class Player: ObservableObject {
    @Published private(set) var takeID: UUID?
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var muted: Set<Int> = []
    @Published private(set) var solo: Set<Int> = []

    /// Niveaux gauche et droite de ce qui sort, en dBFS, pour les aiguilles.
    @Published private(set) var levels: (Double, Double) = (-120, -120)
    private let meterLock = NSLock()
    private var meterQueue: [(Float, Float)] = []

    /// UID de la sortie ; vide = sortie du système.
    var outputUID = "" { didSet { if oldValue != outputUID { unload() } } }

    private var engine: AVAudioEngine?
    private var nodes: [AVAudioPlayerNode] = []
    private var files: [AVAudioFile] = []
    private var base: Double = 0
    private var timer: Timer?

    func load(_ e: TakeEntry) throws {
        unload()
        let eng = AVAudioEngine()
        if !outputUID.isEmpty, let dev = Devices.outputs().first(where: { $0.uid == outputUID }),
           let au = eng.outputNode.audioUnit {
            var id = dev.objectID
            AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        var fs: [AVAudioFile] = []
        for url in e.urls { fs.append(try AVAudioFile(forReading: url)) }
        guard !fs.isEmpty else { throw VigieError("prise vide") }
        for f in fs {
            let n = AVAudioPlayerNode()
            eng.attach(n)
            eng.connect(n, to: eng.mainMixerNode, format: f.processingFormat)
            nodes.append(n)
        }
        // Le bloc arrive toutes les 100 ms environ : on le découpe à 30 images par seconde.
        eng.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buf, _ in
            guard let self, let data = buf.floatChannelData else { return }
            let slice = Int(buf.format.sampleRate / 30)
            let found = DeckMath.slices(Int(buf.frameLength), slice).map { r -> (Float, Float) in
                func peak(_ c: Int) -> Float {
                    var m: Float = 0
                    vDSP_maxmgv(data[c] + r.lowerBound, 1, &m, vDSP_Length(r.count))
                    return m
                }
                return (peak(0), peak(buf.format.channelCount > 1 ? 1 : 0))
            }
            self.meterLock.lock()
            self.meterQueue += found
            if self.meterQueue.count > 12 { self.meterQueue.removeFirst(self.meterQueue.count - 12) }
            self.meterLock.unlock()
        }
        try eng.start()
        engine = eng
        files = fs
        duration = fs.map { Double($0.length) / $0.processingFormat.sampleRate }.max() ?? 0
        position = 0
        takeID = e.id
        muted = []
        solo = []
        applyGains()
    }

    func unload() {
        stopTimer()
        nodes.forEach { $0.stop() }
        engine?.mainMixerNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        nodes = []
        files = []
        playing = false
        takeID = nil
        position = 0
        duration = 0
    }

    func play() {
        guard engine != nil else { return }
        if position >= duration - 0.05 { position = 0 }
        schedule(from: position)
        playing = true
        startTimer()
    }

    func pause() {
        guard playing else { return }
        position = now()
        nodes.forEach { $0.stop() }
        playing = false
        stopTimer()
    }

    func toggle() { playing ? pause() : play() }

    func seek(_ t: Double) {
        let was = playing
        nodes.forEach { $0.stop() }
        position = max(0, min(duration, t))
        if was { schedule(from: position) }
    }

    func toggleMute(_ i: Int) { if muted.contains(i) { muted.remove(i) } else { muted.insert(i) }; applyGains() }
    func toggleSolo(_ i: Int) { if solo.contains(i) { solo.remove(i) } else { solo.insert(i) }; applyGains() }

    private func applyGains() {
        for (i, n) in nodes.enumerated() {
            n.volume = solo.isEmpty ? (muted.contains(i) ? 0 : 1) : (solo.contains(i) ? 1 : 0)
        }
    }

    private func schedule(from t: Double) {
        for (i, n) in nodes.enumerated() {
            n.stop()
            let f = files[i]
            let start = AVAudioFramePosition(t * f.processingFormat.sampleRate)
            guard start < f.length else { continue }
            n.scheduleSegment(f, startingFrame: start, frameCount: AVAudioFrameCount(f.length - start), at: nil)
        }
        base = t
        // Départ commun dans 50 ms : les pistes restent calées entre elles.
        let when = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        nodes.forEach { $0.play(at: when) }
    }

    private func now() -> Double {
        guard let n = nodes.first, let nt = n.lastRenderTime, let pt = n.playerTime(forNodeTime: nt) else { return position }
        return base + max(0, Double(pt.sampleTime) / pt.sampleRate)
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.position = min(self.now(), self.duration)
            self.meterLock.lock()
            let p = self.meterQueue.isEmpty ? (0, 0) : self.meterQueue.removeFirst()
            self.meterLock.unlock()
            func fall(_ v: Float, _ old: Double) -> Double { max(v > 0 ? Double(20 * log10(v)) : -120, old - 1.2) }
            self.levels = (fall(p.0, self.levels.0), fall(p.1, self.levels.1))
            if self.position >= self.duration - 0.01 {
                self.nodes.forEach { $0.stop() }
                self.playing = false
                self.position = 0
                self.stopTimer()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() { timer?.invalidate(); timer = nil; levels = (-120, -120) }
}

/// Ondes détaillées des fichiers, calculées à la demande en arrière-plan.
final class WaveCache: ObservableObject {
    @Published private(set) var peaks: [String: [Float]] = [:]
    private var pending = Set<String>()
    private let queue = DispatchQueue(label: "vigie.waves", qos: .utility)

    func request(_ paths: [String]) {
        for p in paths where peaks[p] == nil && !pending.contains(p) {
            pending.insert(p)
            queue.async {
                let w = Self.load(URL(fileURLWithPath: p)) ?? []
                DispatchQueue.main.async {
                    self.pending.remove(p)
                    self.peaks[p] = w
                }
            }
        }
    }

    func forget(_ paths: [String]) { paths.forEach { peaks[$0] = nil } }

    /// Crêtes linéaires sur `bins` colonnes, tous canaux confondus.
    static func load(_ url: URL, bins: Int = 1200) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return nil }
        let fmt = f.processingFormat
        let cap: AVAudioFrameCount = 65536
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return nil }
        let total = f.length
        let per = Double(total) / Double(bins)
        var out = [Float](repeating: 0, count: bins)
        var frame: Int64 = 0
        while frame < total {
            let want = AVAudioFrameCount(min(Int64(cap), total - frame))
            do { try f.read(into: buf, frameCount: want) } catch { break }
            let n = Int(buf.frameLength)
            guard n > 0, let data = buf.floatChannelData else { break }
            var pos = 0
            while pos < n {
                let g = frame + Int64(pos)
                let b = min(bins - 1, Int(Double(g) / per))
                let binEnd = Int64((Double(b + 1) * per).rounded(.up))
                let seg = max(1, min(n - pos, Int(binEnd - g)))
                for c in 0..<Int(fmt.channelCount) {
                    var m: Float = 0
                    vDSP_maxmgv(data[c] + pos, 1, &m, vDSP_Length(seg))
                    out[b] = max(out[b], m)
                }
                pos += seg
            }
            frame += Int64(n)
        }
        return out
    }
}
