import AppKit
import AVFoundation
import Combine
import Foundation

struct Track: Identifiable, Hashable {
    let id: Int          // canal, compté à partir de 0
    var name: String
    var armed: Bool
    var linked: Bool     // couplée avec la suivante en paire stéréo (pistes impaires)
}

struct TrackSetting: Codable {
    var name: String
    var armed: Bool
    var linked = false
    init(name: String, armed: Bool, linked: Bool) { self.name = name; self.armed = armed; self.linked = linked }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? "Piste"
        armed = ((try? c.decodeIfPresent(Bool.self, forKey: .armed)) ?? nil) ?? true
        linked = ((try? c.decodeIfPresent(Bool.self, forKey: .linked)) ?? nil) ?? false
    }
}

/// Session AZA à laquelle la session Vigie est liée.
struct AZARef: Codable, Equatable {
    var id: Int
    var name: String
}

/// Réglages persistants ; décodage tolérant.
struct Settings: Codable {
    var session = "Session"
    var baseFolder = Settings.macFolder
    var folders: [String] = []      // tous les dossiers de prises déjà choisis, sur tous les disques
    var toRepair: [UUID] = []       // prises coupées par un disque arraché : à réparer à son retour
    var deviceUID: String?
    var outputUID = ""
    var tracks: [String: [TrackSetting]] = [:]
    var auto = false
    var thresholdDB = -40.0
    var stopAfter = 5.0
    var preroll = 2.0
    var retroMinutes = 3.0
    var backupFolder = ""
    var aza: AZARef?

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = Settings()
        func get<T: Decodable>(_ k: CodingKeys, _ v: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? v }
        session = get(.session, def.session)
        baseFolder = get(.baseFolder, def.baseFolder)
        folders = get(.folders, [])
        toRepair = get(.toRepair, [])
        deviceUID = (try? c.decodeIfPresent(String.self, forKey: .deviceUID)) ?? nil
        outputUID = get(.outputUID, "")
        tracks = get(.tracks, [:])
        auto = get(.auto, false)
        thresholdDB = get(.thresholdDB, def.thresholdDB)
        stopAfter = get(.stopAfter, def.stopAfter)
        preroll = get(.preroll, def.preroll)
        retroMinutes = get(.retroMinutes, def.retroMinutes)
        backupFolder = get(.backupFolder, "")
        aza = (try? c.decodeIfPresent(AZARef.self, forKey: .aza)) ?? nil
    }

    /// Essais : VIGIE_SUPPORT=<dossier> range réglages et carnet ailleurs, sans toucher aux vrais.
    static let demoFolder = ProcessInfo.processInfo.environment["VIGIE_SUPPORT"].flatMap { $0.isEmpty ? nil : $0 }
    static var isDemo: Bool { demoFolder != nil }
    /// Le dossier des prises sur ce Mac ; une démo a le sien.
    static let macFolder = demoFolder.map { $0 + "/Prises" } ?? NSHomeDirectory() + "/Music/Vigie"

    static var url: URL {
        let dir = demoFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vigie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("settings.json")
    }
    static func load() -> Settings {
        guard let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }
    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(self) { try? data.write(to: Settings.url, options: .atomic) }
    }
}

/// Ce qui bouge 30 fois par seconde, à part : le carnet ne se redessine pas
/// à chaque mouvement de vumètre.
final class Live: ObservableObject {
    @Published var levels: [Float] = []   // dBFS affichés
    @Published var clips: [Bool] = []
    @Published var elapsed: TimeInterval = 0
    @Published var wave: [Float] = []     // crêtes de 50 ms de la prise en cours
    @Published var recent: [Float] = []   // 10 dernières secondes hors prise
    @Published var retro: Double = 0      // secondes que « garder » écrirait
    @Published var markers: [Double] = [] // repères de la prise en cours (s)
    @Published var saturating: [String] = [] // pistes qui ont saturé dans la prise en cours
}

final class Store: ObservableObject {
    @Published var devices: [AudioDevice] = []
    @Published var outputs: [AudioDevice] = []
    @Published private(set) var deviceUID = ""
    @Published var outputUID: String
    @Published var session: String
    @Published var baseFolder: URL
    @Published var tracks: [Track] = []
    @Published var auto: Bool
    @Published var thresholdDB: Double
    @Published var stopAfter: Double
    @Published var preroll: Double
    @Published var retroMinutes: Double
    /// Message bref pour la barre des menus (« ✓ GARDÉ 1:12 »), effacé après 3 s.
    @Published private(set) var flash: String?
    @Published private(set) var recording = false { didSet { backup.recording = recording } }
    @Published private(set) var backupFolder: URL?
    @Published private(set) var backupState: BackupState = .off
    /// Sessions AZA récentes ; nil si AZA n'est pas installé ou illisible.
    @Published private(set) var azaSessions: [AZASession]?
    @Published private(set) var aza: AZARef?
    @Published private(set) var current: TakeInfo?
    @Published var carnet: [TakeEntry]
    @Published var selectedID: UUID?
    @Published private(set) var missing: Set<UUID> = []
    @Published var message: String?
    @Published private(set) var archiving: String?   // « FLAC 2/5 » pendant l'archivage
    private var archiveQueue: [UUID] = []
    private var archiveSaved: Int64 = 0
    private var archiveDone = 0
    private var archiveFailed: [String] = []
    @Published private(set) var micDenied = false
    @Published private(set) var freeBytes: Int64 = 0
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var dropped: UInt64 = 0

    // Disques (StoreDisks.swift)
    @Published var disks: [Disk] = []
    @Published var mountedIDs: Set<String> = Disks.mounted()
    @Published var moving: MoveState?
    @Published var trashing = false
    @Published var sizes: [UUID: Int64] = [:]
    @Published var showDisks = false
    var mover: Mover?
    let moveQueue = DispatchQueue(label: "vigie.deplacement", qos: .utility)

    let recorder = Recorder()
    let live = Live()
    let player = Player()
    let waves = WaveCache()
    let backup = Backup()
    var settings: Settings
    private var bag = Set<AnyCancellable>()
    private var meterTimer: Timer?
    private var ticks = 0
    private var activity: NSObjectProtocol?
    private var recActivity: NSObjectProtocol?

    init() {
        settings = Settings.load()
        session = settings.session
        baseFolder = URL(fileURLWithPath: settings.baseFolder, isDirectory: true)
        outputUID = settings.outputUID
        auto = settings.auto
        thresholdDB = settings.thresholdDB
        stopAfter = settings.stopAfter
        preroll = settings.preroll
        retroMinutes = settings.retroMinutes
        backupFolder = settings.backupFolder.isEmpty ? nil : URL(fileURLWithPath: settings.backupFolder, isDirectory: true)
        let saved = settings
        aza = saved.aza.flatMap { $0.name == saved.session ? $0 : nil }
        carnet = CarnetFile.load()
        selectedID = nil
        player.outputUID = settings.outputUID
        recorder.onEvent = { [weak self] e in self?.handle(e) }
        // Pas d'App Nap : l'entrée doit rester réveillée.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                         reason: "Vigie écoute les entrées")
    }

    func launch() {
        refreshDevices()
        Devices.watch { [weak self] in self?.refreshDevices() }

        // @Published prévient AVANT le changement : on lit l'état après un court délai.
        let changes = Publishers.MergeMany(
            $session.map { _ in () }.eraseToAnyPublisher(),
            $tracks.map { _ in () }.eraseToAnyPublisher(),
            $baseFolder.map { _ in () }.eraseToAnyPublisher(),
            $auto.map { _ in () }.eraseToAnyPublisher(),
            $thresholdDB.map { _ in () }.eraseToAnyPublisher(),
            $stopAfter.map { _ in () }.eraseToAnyPublisher(),
            $preroll.map { _ in () }.eraseToAnyPublisher(),
            $outputUID.map { _ in () }.eraseToAnyPublisher(),
            $retroMinutes.map { _ in () }.eraseToAnyPublisher())
            .dropFirst(9)
        changes.debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] in self?.pushConfig() }.store(in: &bag)
        changes.debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] in self?.persist() }.store(in: &bag)
        $carnet.dropFirst().debounce(for: .milliseconds(600), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                CarnetFile.save(self.carnet)
                self.refreshReports()
                self.syncBackup()
            }.store(in: &bag)
        reportPrints = Self.reportPrints(carnet)
        backup.report = { [weak self] s in DispatchQueue.main.async { self?.backupState = s } }
        // Un disque qui revient : on copie ce qui attendait.
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            // Tout de suite : si le disque de travail est parti, la prochaine prise va sur ce Mac.
            ws.publisher(for: n).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refreshMounts() }.store(in: &bag)
            ws.publisher(for: n).delay(for: .seconds(1), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.disksChanged() }.store(in: &bag)
        }
        // Ondes détaillées de la prise choisie, calculées dès la sélection.
        $selectedID.receive(on: RunLoop.main)
            .sink { [weak self] id in
                guard let self, let e = self.carnet.first(where: { $0.id == id }) else { return }
                self.waves.request(e.files)
            }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refreshMissing(); self?.refreshDisk(); self?.syncBackup(); self?.refreshAZA() }.store(in: &bag)
        // Un nom de session tapé à la main défait le lien avec AZA.
        $session.sink { [weak self] v in
            guard let self, let a = self.aza, a.name != v else { return }
            self.aza = nil
        }.store(in: &bag)

        let start = { [weak self] in
            guard let self else { return }
            let uid = self.settings.deviceUID.flatMap { u in self.devices.contains { $0.uid == u } ? u : nil }
                ?? Devices.defaultInputUID() ?? self.devices.first?.uid
            if let uid { self.selectDevice(uid) }
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                DispatchQueue.main.async { self?.micDenied = !ok; start() }
            }
        default:
            micDenied = true
            start()
        }

        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        meterTimer = t
        refreshDisk()
        refreshMissing()
        repairReturned()
        recoverInterrupted()
        selectedID = carnet.first?.id
        rescan()
        syncBackup()
        refreshAZA()

        // Essai : VIGIE_TONE=<s> injecte <s> secondes de notes, puis 4 s de silence, en boucle.
        if let v = ProcessInfo.processInfo.environment["VIGIE_TONE"] {
            let len = max(1, Double(v) ?? 1.5)
            // VIGIE_TONE_GAIN=1.6 : notes trop fortes, pour essayer l'alerte de saturation.
            let gain = Float(ProcessInfo.processInfo.environment["VIGIE_TONE_GAIN"] ?? "") ?? 0.5
            if Settings.isDemo { recorder.demoTone = .init(on: len, off: 4, gain: gain); return }
            let t = Timer(timeInterval: len + 4, repeats: true) { [weak self] _ in
                self?.recorder.injectTone(seconds: len, amplitude: gain)
            }
            RunLoop.main.add(t, forMode: .common)
        }
    }

    // MARK: Entrées / sorties

    func refreshDevices() {
        devices = Devices.inputs()
        outputs = Devices.outputs()
        if !deviceUID.isEmpty, !devices.contains(where: { $0.uid == deviceUID }), !recording {
            recorder.close()
            message = "L'entrée sélectionnée a disparu."
            deviceUID = ""
            tracks = []
        }
    }

    func selectDevice(_ uid: String) {
        guard !recording, let dev = devices.first(where: { $0.uid == uid }) else { return }
        if !deviceUID.isEmpty { settings.tracks[deviceUID] = trackSettings }
        deviceUID = uid
        settings.deviceUID = uid
        let saved = settings.tracks[uid] ?? []
        var list: [Track] = (0..<dev.inputs).map { ch in
            if ch < saved.count { return Track(id: ch, name: saved[ch].name, armed: saved[ch].armed, linked: saved[ch].linked) }
            let driver = Devices.channelName(dev.objectID, ch)
            return Track(id: ch, name: driver.isEmpty ? "Entrée \(ch + 1)" : driver, armed: true, linked: false)
        }
        for i in list.indices where list[i].linked && (i % 2 == 1 || i + 1 >= list.count) { list[i].linked = false }
        tracks = list
        recorder.configure(config)
        do {
            if let r = recorder.close() { finishTake(r) }
            try recorder.open(dev.objectID)
            if message?.hasPrefix("Impossible d'ouvrir") == true || message?.hasPrefix("L'entrée") == true { message = nil }
        } catch {
            message = "Impossible d'ouvrir \(dev.name) : \(error.localizedDescription)"
        }
        sampleRate = recorder.sampleRate
        if recorder.isOpen, recorder.channels != tracks.count {
            tracks = Array(tracks.prefix(recorder.channels))
        }
        recorder.configure(config)
        live.levels = Array(repeating: -120, count: tracks.count)
        live.clips = Array(repeating: false, count: tracks.count)
        persist()
    }

    func selectOutput(_ uid: String) {
        outputUID = uid
        player.outputUID = uid
    }

    var device: AudioDevice? { devices.first { $0.uid == deviceUID } }

    /// Pistes armées regroupées : une paire stéréo liée = un seul fichier.
    var groups: [TrackGroup] {
        var g: [TrackGroup] = []
        var i = 0
        while i < tracks.count {
            let t = tracks[i]
            if t.linked && i + 1 < tracks.count {
                if t.armed { g.append(TrackGroup(chans: [t.id, tracks[i + 1].id], name: t.name)) }
                i += 2
            } else {
                if t.armed { g.append(TrackGroup(chans: [t.id], name: t.name)) }
                i += 1
            }
        }
        return g
    }

    var armedChannels: Int { groups.reduce(0) { $0 + $1.chans.count } }

    func isPartner(_ t: Track) -> Bool { t.id % 2 == 1 && t.id > 0 && tracks.first { $0.id == t.id - 1 }?.linked == true }

    func setAllArmed(_ on: Bool) {
        guard !recording else { return }
        for i in tracks.indices { tracks[i].armed = on }
    }

    private var config: RecConfig {
        RecConfig(auto: auto, threshold: Float(pow(10, thresholdDB / 20)), stopAfter: stopAfter,
                  preroll: preroll, retroMinutes: retroMinutes, groups: groups, base: activeBase, session: session)
    }

    func pushConfig() { recorder.configure(config) }

    // MARK: Prise

    func toggle() { recording ? recorder.stopManual() : start() }

    func start() {
        guard recorder.isOpen else { message = "Aucune entrée ouverte."; return }
        guard !groups.isEmpty else { message = "Aucune piste armée."; return }
        recorder.configure(config)
        recorder.startManual()
    }

    /// Rattrapage : écrit ce qui vient d'être joué hors prise.
    func keepRecent() {
        guard recorder.isOpen else { message = "Aucune entrée ouverte."; return }
        guard !recording else { flashMessage("EN PRISE"); return }
        guard !groups.isEmpty else { message = "Aucune piste armée."; return }
        recorder.configure(config)
        recorder.keepRecent()
    }

    /// Repère : pendant une prise, à l'instant présent ; à l'écoute, à la
    /// position de lecture de la prise sélectionnée.
    func addMarker() {
        if recording { recorder.addMarker(); return }
        guard let e = selected, player.takeID == e.id else { flashMessage("PAS DE PRISE"); return }
        let t = player.position
        guard !e.markers.contains(where: { abs($0 - t) < 0.2 }) else { return }
        setMarkers(e, (e.markers + [t]).sorted())
        flashMessage("◆ REPÈRE")
    }

    func removeMarker(_ e: TakeEntry, _ t: Double) {
        setMarkers(e, e.markers.filter { $0 != t })
    }

    private func setMarkers(_ e: TakeEntry, _ m: [Double]) {
        update(e.id) { $0.markers = m }
        let urls = e.urls
        DispatchQueue.global(qos: .utility).async { urls.forEach { Wav.writeCues($0, m) } }
    }

    /// Au lancement : une prise restée ouverte (plantage, coupure de courant)
    /// est réparée et remise dans le carnet.
    private func recoverInterrupted() {
        guard let p = PendingTake.load() else { return }
        PendingTake.clear()
        guard !carnet.contains(where: { $0.id == p.id }) else { return }
        if let e = p.recover() {
            carnet.insert(e, at: carnet.firstIndex { $0.date < e.date } ?? carnet.count)
            message = String(format: "Prise récupérée après une interruption : %@ (%d:%02d)", e.stem, Int(e.seconds) / 60, Int(e.seconds) % 60)
        } else {
            message = "Une prise interrompue n'a pas pu être récupérée : \(p.stem)"
        }
    }

    /// Mémoire de rattrapage pleine, en octets.
    var retroBytes: Double {
        Recorder.memoryBytes(channels: tracks.count, rate: max(sampleRate, 48000), minutes: retroMinutes)
    }

    private var flashWork: DispatchWorkItem?
    func flashMessage(_ s: String) {
        flash = s
        flashWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func handle(_ e: RecEvent) {
        switch e {
        case .started(let info):
            current = info
            recording = true
            pending = PendingTake(id: info.id, date: info.date, session: info.session, stem: info.stem,
                                  files: info.files.map(\.path), labels: info.labels, auto: info.auto, markers: [])
            pending?.save()
            live.markers = []
            live.wave = []
            live.elapsed = 0
            live.saturating = []
            message = nil
            recActivity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Vigie enregistre")
        case .ended(let r):
            finishTake(r)
            if r.info.retro {
                let s = Int(Double(r.frames) / max(1, r.rate))
                flashMessage(String(format: "✓ GARDÉ %d:%02d", s / 60, s % 60))
            }
        case .marker(let t):
            live.markers.append(t)
            pending?.markers.append(t)
            pending?.save()
            flashMessage("◆ REPÈRE \(live.markers.count)")
        case .error(let m):
            message = m
            refreshMounts()
            if m.hasPrefix("Rien à garder") { flashMessage("RIEN À GARDER") }
            if recording { recorder.stopManual() }
            // Disque de travail parti : le mode auto continue, sur ce Mac.
            if !recording && auto && m.hasPrefix("Enregistrement impossible") {
                if baseAbsent { pushConfig() } else { auto = false }
            }
        }
    }

    private var pending: PendingTake?

    private func finishTake(_ r: TakeResult) {
        pending = nil
        PendingTake.clear()
        live.markers = []
        recording = false
        current = nil
        if let a = recActivity { ProcessInfo.processInfo.endActivity(a) }
        recActivity = nil
        var entry = TakeEntry(r)
        if let a = aza, a.name == entry.session { entry.azaSession = a.id }
        live.saturating = []
        if entry.saturated {
            let names = entry.clipped.compactMap { $0 < entry.labels.count ? entry.labels[$0] : nil }.joined(separator: ", ")
            let ranges = entry.clipRanges
            let when = ranges.prefix(4).map { entry.clipRangeText($0, Fmt.dur) }.joined(separator: ", ") + (ranges.count > 4 ? "…" : "")
            message = "Prise \(Naming.time(entry.date)) saturée : \(names) (à \(when)). Baisse le gain sur la machine ou l'interface."
        }
        if let f = entry.files.first, !Disks.isMounted(f) {
            settings.toRepair.append(entry.id)
            settings.save()
            message = "« \(Disks.name(of: Disks.id(of: f))) » a été débranché pendant la prise. Rebranche-le : Vigie réparera ce qui a été écrit."
        }
        carnet.insert(entry, at: 0)
        waves.forget(entry.files)
        if !player.playing { selectedID = entry.id }
        waves.request(entry.files)
        refreshDisk()
    }

    /// À la fermeture : on termine proprement la prise (en-têtes WAV écrits).
    func shutdown() {
        mover?.cancel()
        if let r = recorder.finish() { finishTake(r) }
        CarnetFile.save(carnet)
        persist()
        player.unload()
        recorder.close()
    }

    // MARK: Compte rendu de jam

    /// Empreinte de chaque groupe (session × jour) au dernier passage : seuls
    /// les groupes qui ont bougé voient leur compte rendu réécrit.
    private var reportPrints: [JamReport.Group: Int] = [:]

    private static func reportPrints(_ carnet: [TakeEntry]) -> [JamReport.Group: Int] {
        Dictionary(grouping: carnet, by: JamReport.group).mapValues { takes in
            var h = Hasher()
            for t in takes.sorted(by: { $0.date < $1.date }) {
                h.combine(t.id); h.combine(t.note); h.combine(t.star); h.combine(t.markers)
                h.combine(t.files); h.combine(t.labels); h.combine(t.seconds); h.combine(t.azaSession); h.combine(t.clipTimes)
            }
            return h.finalize()
        }
    }

    func azaTitle(_ id: Int) -> String? { azaSessions?.first { $0.id == id }?.label }

    private func refreshReports() {
        // Pendant un déplacement, un compte rendu réécrit au mauvais endroit
        // séparerait les notes : on attend la fin.
        guard moving == nil else { return }
        let now = Self.reportPrints(carnet)
        let changed = Set(now.filter { reportPrints[$0.key] != $0.value }.keys)
        reportPrints = now
        guard !changed.isEmpty else { return }
        JamReport.refresh(carnet, only: changed, azaTitle: azaTitle)
    }

    /// Écrit le compte rendu d'un groupe (s'il n'existe pas encore) et l'ouvre.
    func openReport(_ g: JamReport.Group) {
        let takes = carnet.filter { JamReport.group($0) == g }
        guard let u = JamReport.write(takes, azaTitle: takes.compactMap(\.azaSession).first.flatMap(azaTitle)) else {
            message = "Compte rendu impossible : le dossier des prises de \(g.session) (\(g.day)) a disparu."
            return
        }
        NSWorkspace.shared.open(u)
    }

    // MARK: Carnet

    var selected: TakeEntry? { carnet.first { $0.id == selectedID } }

    func update(_ id: UUID, _ change: (inout TakeEntry) -> Void) {
        guard let i = carnet.firstIndex(where: { $0.id == id }) else { return }
        change(&carnet[i])
    }

    func play(_ e: TakeEntry) {
        selectedID = e.id
        do {
            if player.takeID != e.id { try player.load(e) }
            player.toggle()
        } catch {
            message = "Lecture impossible : \(error.localizedDescription)"
        }
    }

    func playLast() {
        guard let e = carnet.first else { return }
        if player.takeID == e.id && player.playing { player.pause(); return }
        if player.takeID == e.id { player.seek(0) }
        play(e)
    }

    // MARK: Archivage FLAC

    /// Prises que propose ARCHIVER : plus de 30 jours, hors favoris, fichiers présents.
    var archiveCandidates: [TakeEntry] {
        carnet.filter { Archive.eligible($0, days: Archive.defaultDays) && !missing.contains($0.id) }
    }

    /// Archive les prises une à une, hors enregistrement ; s'arrête si une prise commence.
    func archive(_ entries: [TakeEntry]) {
        guard archiving == nil, idleDisks else { return }
        archiveQueue = entries.filter { Archive.canArchive($0) && !missing.contains($0.id) }.map(\.id)
        archiveSaved = 0; archiveDone = 0; archiveFailed = []
        archiveNext(total: archiveQueue.count)
    }

    private func archiveNext(total: Int) {
        guard !archiveQueue.isEmpty, !recording else { archiveEnd(stopped: !archiveQueue.isEmpty); return }
        let id = archiveQueue.removeFirst()
        guard let e = carnet.first(where: { $0.id == id }) else { archiveNext(total: total); return }
        archiving = "FLAC \(archiveDone + archiveFailed.count + 1)/\(total)"
        if player.takeID == e.id { player.unload() }
        DispatchQueue.global(qos: .utility).async {
            let r = Result { try Archive.run(e) }
            DispatchQueue.main.async {
                switch r {
                case .success(let a):
                    self.update(e.id) { $0.files = a.files }
                    self.waves.forget(e.files)
                    if self.selectedID == e.id { self.waves.request(a.files) }
                    self.archiveSaved += a.saved
                    self.archiveDone += 1
                case .failure(let err):
                    self.archiveFailed.append("\(Naming.time(e.date)) : \(err.localizedDescription)")
                }
                self.archiveNext(total: total)
            }
        }
    }

    private func archiveEnd(stopped: Bool) {
        archiving = nil
        archiveQueue = []
        refreshDisk()
        var m = "\(archiveDone) prise\(archiveDone > 1 ? "s" : "") archivée\(archiveDone > 1 ? "s" : "") en FLAC · "
            + ByteCountFormatter.string(fromByteCount: archiveSaved, countStyle: .file) + " gagnés (les WAV sont dans la corbeille du Finder)."
        if stopped { m += " Arrêté : une prise a commencé." }
        if !archiveFailed.isEmpty { m += " Échec, WAV gardés : " + archiveFailed.prefix(3).joined(separator: " · ") }
        message = m
    }

    func trash(_ e: TakeEntry) {
        guard idleDisks else { return }
        if let d = absentDisk(e) { message = "Disque « \(d) » débranché : rebranche-le pour jeter cette prise."; return }
        if player.takeID == e.id { player.unload() }
        let existing = (e.urls + [Sheets.url(e)].compactMap { $0 }).filter { FileManager.default.fileExists(atPath: $0.path) }
        let finish = { [weak self] in
            guard let self else { return }
            self.carnet.removeAll { $0.id == e.id }
            if self.selectedID == e.id { self.selectedID = self.carnet.first?.id }
            self.waves.forget(e.files)
            self.refreshDisk()
        }
        guard !existing.isEmpty else { finish(); return }
        NSWorkspace.shared.recycle(existing) { _, err in
            DispatchQueue.main.async {
                if let err { self.message = "Corbeille impossible : \(err.localizedDescription)" } else { finish() }
            }
        }
    }

    /// En tâche de fond : un partage réseau endormi peut mettre du temps à répondre.
    func refreshMissing() {
        let all = carnet.map { ($0.id, $0.files) }, on = Disks.mounted()
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let gone = Set(all.filter { _, files in !files.allSatisfy { on.contains(Disks.id(of: $0)) && fm.fileExists(atPath: $0) } }.map(\.0))
            DispatchQueue.main.async { if self.missing != gone { self.missing = gone } }
        }
    }

    // MARK: Divers

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Choisir"
        p.directoryURL = activeBase
        if p.runModal() == .OK, let url = p.url { work(in: url) }
    }

    // MARK: AZA

    func refreshAZA() {
        DispatchQueue.global(qos: .utility).async {
            let list = AZALink.recent()
            DispatchQueue.main.async { if self.azaSessions != list { self.azaSessions = list } }
        }
    }

    /// Prend le nom de prise de la session AZA comme nom de session Vigie.
    func linkAZA(_ s: AZASession) {
        guard !recording else { return }
        session = s.vigieName
        aza = AZARef(id: s.id, name: s.vigieName)
        persist()
    }

    // MARK: Sauvegarde

    func syncBackup() { backup.sync(carnet, to: backupFolder) }

    func chooseBackup() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Copier ici"
        p.message = "Dossier de copie : de préférence sur un autre disque que les prises."
        p.directoryURL = backupFolder ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)
        guard p.runModal() == .OK, let url = p.url?.standardizedFileURL else { return }
        if allFolders.contains(where: { Self.nested(url, $0) }) {
            message = "Le dossier de copie ne peut pas être dans le dossier des prises, ni l'inverse."
            return
        }
        let vol = { (u: URL) in (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        if let x = vol(url), let y = vol(baseFolder), x.isEqual(y) {
            message = "Copie sur le même disque que les prises : elle ne protège pas d'une panne de ce disque."
        }
        backupFolder = url
        settings.backupFolder = url.path
        settings.save()
        syncBackup()
    }

    func clearBackup() {
        backupFolder = nil
        settings.backupFolder = ""
        settings.save()
        backupState = .off
    }

    /// Relit les fiches du dossier des prises : remet au carnet les prises qui
    /// n'y sont pas (carnet perdu, prises copiées d'ailleurs) et retrouve
    /// celles dont le dossier a bougé.
    func rescan() {
        guard moving == nil else { return }
        let on = Disks.mounted()
        let folders = allFolders.filter { on.contains(Disks.id(of: $0.path)) }
        let entries = carnet.map { ($0.id, $0.files) }
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let known = Set(entries.filter { $0.1.allSatisfy { on.contains(Disks.id(of: $0)) && fm.fileExists(atPath: $0) } }.map(\.0))
            let found = folders.flatMap { Sheets.scan($0, skip: known) }
            DispatchQueue.main.async { self.merge(found) }
        }
    }

    private func merge(_ found: [TakeEntry]) {
        guard moving == nil, !trashing else { return }
        var added = 0, moved = 0
        for f in found {
            if let i = carnet.firstIndex(where: { $0.id == f.id }) {
                let e = carnet[i]
                if e.files != f.files, !e.files.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) {
                    carnet[i].files = f.files
                    carnet[i].labels = f.labels
                    moved += 1
                }
            } else {
                carnet.insert(f, at: carnet.firstIndex { $0.date < f.date } ?? carnet.count)
                added += 1
            }
        }
        if added + moved > 0 {
            refreshMissing()
            if selectedID == nil { selectedID = carnet.first?.id }
            if let e = selected {
                if player.takeID == e.id { player.unload() }
                waves.request(e.files)
            }
            var parts: [String] = []
            if added > 0 { parts.append("\(added) prise\(added > 1 ? "s" : "") ajoutée\(added > 1 ? "s" : "") au carnet") }
            if moved > 0 { parts.append("\(moved) retrouvée\(moved > 1 ? "s" : "") à un nouvel emplacement") }
            let m = "Dossier relu : " + parts.joined(separator: ", ") + "."
            message = message.map { $0 + " · " + m } ?? m
        }
    }

    func reveal(_ e: TakeEntry) { NSWorkspace.shared.activateFileViewerSelecting(e.urls) }
    func revealFolder() {
        let dir = Naming.folder(base: activeBase, session: session, date: Date())
        let target = FileManager.default.fileExists(atPath: dir.path) ? dir : activeBase
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.open(target)
    }

    func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func tick() {
        ticks += 1
        let peaks = recorder.takePeaks()
        if peaks.count == live.levels.count {
            var next = live.levels
            var clips = live.clips
            var clipped = false
            for (i, p) in peaks.enumerated() {
                let db = p > 0 ? max(-120, 20 * log10(p)) : -120
                next[i] = max(db, next[i] - 1.2)   // retombée ≈ 36 dB/s
                if p >= 0.999 && !clips[i] { clips[i] = true; clipped = true }
            }
            live.levels = next
            if clipped { live.clips = clips }
        }
        if recording, let cur = current {
            let hit = recorder.clippedNow
            if hit.count != live.saturating.count {
                live.saturating = hit.sorted().compactMap { $0 < cur.labels.count ? cur.labels[$0] : nil }
            }
        }
        if recording, let s = current?.date {
            live.elapsed = Date().timeIntervalSince(s)
            if ticks % 2 == 0 {
                let more = recorder.waveSince(live.wave.count)
                if !more.isEmpty { live.wave += more }
            }
        } else if ticks % 2 == 0 {
            live.recent = recorder.recent()
        }
        if ticks % 15 == 0 {
            let r = recording ? 0 : recorder.retroAvailable
            if abs(r - live.retro) >= 0.5 || (r == 0) != (live.retro == 0) { live.retro = r }
        }
        let d = recorder.droppedFrames
        if d != dropped { dropped = d }
    }

    func refreshDisk() {
        let base = activeBase
        DispatchQueue.global(qos: .userInitiated).async {
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let f = Disks.free(base)
            DispatchQueue.main.async { if base == self.activeBase { self.freeBytes = f } }
        }
        if showDisks { refreshDisks(); refreshSizes() }
    }

    /// Heures d'enregistrement restantes avec les pistes armées.
    var hoursLeft: Double? { hours(in: freeBytes) }
    func hours(in free: Int64) -> Double? {
        let perSec = Double(max(armedChannels, 1)) * max(sampleRate, 48000) * 3
        return free > 0 ? Double(free) / perSec / 3600 : nil
    }

    private var trackSettings: [TrackSetting] { tracks.map { TrackSetting(name: $0.name, armed: $0.armed, linked: $0.linked) } }

    func persist() {
        settings.session = session
        settings.baseFolder = baseFolder.path
        settings.outputUID = outputUID
        settings.auto = auto
        settings.thresholdDB = thresholdDB
        settings.stopAfter = stopAfter
        settings.preroll = preroll
        settings.retroMinutes = retroMinutes
        settings.backupFolder = backupFolder?.path ?? ""
        settings.aza = aza
        if !deviceUID.isEmpty { settings.tracks[deviceUID] = trackSettings }
        settings.save()
    }
}
