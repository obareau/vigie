import Foundation

extension SelfTest {
    /// `--selftest-disks <dossier A> <dossier B>` : déplacement et corbeille sur
    /// de fausses prises. A et B gagnent à être sur deux images disque.
    static func disks(_ args: [String]) -> Int32 {
        guard args.count >= 2 else { print("✗ deux dossiers ?"); return 1 }
        let fm = FileManager.default
        let A = URL(fileURLWithPath: args[0]).appendingPathComponent("essai-a", isDirectory: true)
        let B = URL(fileURLWithPath: args[1]).appendingPathComponent("essai-b", isDirectory: true)
        guard !fm.fileExists(atPath: A.path), !fm.fileExists(atPath: B.path) else { print("✗ essai-a / essai-b existent déjà"); return 1 }
        defer { try? fm.removeItem(at: A); try? fm.removeItem(at: B) }
        var ok = true
        func check(_ c: Bool, _ what: String) { print((c ? "✓ " : "✗ ") + what); ok = ok && c }
        func has(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }
        func bytes(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
        let d0 = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18, minute: 55))!

        func take(_ session: String, _ offset: Double, size: Int = 300_000, export: Bool = false) -> TakeEntry {
            var e = TakeEntry()
            e.date = d0.addingTimeInterval(offset); e.session = session
            e.stem = Naming.takeBase(session: session, date: e.date)
            let dir = Naming.folder(base: A, session: session, date: e.date)
            try! fm.createDirectory(at: dir.appendingPathComponent("Exports"), withIntermediateDirectories: true)
            e.labels = ["T01 Synthé", "T02 Basse"]; e.seconds = 10
            e.files = ["T01_Synthé", "T02_Basse"].map { dir.appendingPathComponent("\(e.stem)_\($0).wav").path }
            for f in e.urls { try! bytes(size).write(to: f) }
            if export { try! bytes(1000).write(to: dir.appendingPathComponent("Exports/\(e.stem)_mix.wav")) }
            Sheets.write(e, Sheets.encode(e)!)
            return e
        }
        func there(_ e: TakeEntry, _ base: URL) -> [URL] {
            let dir = Naming.folder(base: base, session: e.session, date: e.date)
            return e.files.map { dir.appendingPathComponent(($0 as NSString).lastPathComponent) }
        }

        // 1. Une session sur deux jours, un export, un compte rendu annoté, un fichier étranger.
        let a = take("Jam du soir", 0, export: true), b = take("Jam du soir", 600), c = take("Jam du soir", 86_400)
        let want = a.urls.map { try! Data(contentsOf: $0) }
        let rep = JamReport.write([a, b])!
        try! String(contentsOf: rep, encoding: .utf8).replacingOccurrences(of: JamReport.notesPlaceholder, with: "Refaire le pont.").write(to: rep, atomically: true, encoding: .utf8)
        let stranger = rep.deletingLastPathComponent().appendingPathComponent("photo.jpg")
        try! bytes(50).write(to: stranger)
        var m = Mover(), order: [String] = []
        m.commit = { e, files in
            order.append(e.stem)
            return e.urls.allSatisfy(has) && files.allSatisfy { has(URL(fileURLWithPath: $0)) }   // rien de retiré avant
        }
        var r = m.run([a, b, c], to: B)
        check(r.moved == 3 && r.failed.isEmpty && r.kept.isEmpty && order.count == 3, "3 prises déplacées, carnet prévenu avant tout retrait")
        check(there(a, B).map { try? Data(contentsOf: $0) } == want, "contenu identique à l'arrivée")
        check(!a.urls.contains(where: has) && !has(Sheets.url(a)!), "originaux et fiche retirés")
        let dirB = there(a, B)[0].deletingLastPathComponent()
        check(has(dirB.appendingPathComponent("Exports/\(a.stem)_mix.wav")), "exports emportés")
        check((try? String(contentsOf: dirB.appendingPathComponent(rep.lastPathComponent), encoding: .utf8))?.contains("Refaire le pont.") == true && !has(rep), "compte rendu et notes emportés")
        check(has(stranger) && r.strangers == 1, "fichier étranger laissé en place, et compté")
        check(!has(TakeFiles.folder(c)!), "dossier du jour vidé : retiré")
        check(Set(Sheets.scan(B, skip: [a.id, b.id, c.id]).map(\.id)) == [a.id, b.id, c.id], "carnet reconstructible depuis B")

        // 2. Notes des deux côtés.
        let n = take("Jam du soir", 1200)
        let rep2 = JamReport.write([n])!
        try! String(contentsOf: rep2, encoding: .utf8).replacingOccurrences(of: JamReport.notesPlaceholder, with: "Seconde note.").write(to: rep2, atomically: true, encoding: .utf8)
        _ = Mover().run([n], to: B)
        let merged = JamReport.existingNotes((try? String(contentsOf: dirB.appendingPathComponent(rep.lastPathComponent), encoding: .utf8)) ?? "")
        check(merged.contains("Refaire le pont.") && merged.contains("Seconde note."), "notes des deux comptes rendus gardées")

        // 3. Même nom, autre contenu : refus, rien ne bouge.
        let x = take("Conflit", 0)
        let clash = there(x, B)[1]
        try! fm.createDirectory(at: clash.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! bytes(300_000).write(to: clash)
        r = Mover().run([x], to: B)
        check(r.moved == 0 && r.failed.count == 1 && x.urls.allSatisfy(has) && has(Sheets.url(x)!) && has(clash) && !has(there(x, B)[0]), "nom déjà pris : originaux gardés, rien d'écrasé, rien d'à moitié")
        // Même nom, même contenu (reprise) : accepté.
        try! fm.removeItem(at: clash); try! fm.copyItem(at: x.urls[1], to: clash)
        r = Mover().run([x], to: B)
        check(r.moved == 1 && !x.urls.contains(where: has), "déplacement interrompu : repris sans recopier")

        // 4. Le carnet refuse : rien n'est retiré.
        let y = take("Carnet", 0)
        m = Mover(); m.commit = { _, _ in false }
        r = m.run([y], to: B)
        check(r.moved == 0 && y.urls.allSatisfy(has) && has(Sheets.url(y)!) && !there(y, B).contains(where: has), "carnet impossible à écrire : originaux gardés")

        // 5. Prise en cours : la copie attend. Puis arrêt en plein milieu.
        let big = take("Longue", 0, size: 24_000_000), big2 = take("Longue", 900, size: 24_000_000)
        m = Mover()
        var pause = true, sawPause = false
        m.paused = { pause }
        m.progress = { _, f, _, p in
            if p { sawPause = sawPause || !there(big, B).contains(where: has); DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { pause = false } }
            if f > 0.7 { m.cancel() }
        }
        r = m.run([big, big2], to: B)
        check(sawPause, "en pause pendant une prise")
        check(r.cancelled && r.moved == 1 && there(big, B).allSatisfy(has) && big2.urls.allSatisfy(has) && !there(big2, B).contains(where: has), "arrêt : une prise arrivée entière, l'autre intacte au départ")
        let left = (fm.enumerator(at: B, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "partiel" }
        check(left.isEmpty, "aucun .partiel laissé")

        // 6. Corbeille.
        let t1 = take("À jeter", 0, export: true), t2 = take("À jeter", 86_400), t3 = take("Mixte", 0), t4 = take("Mixte", 600)
        JamReport.write([t1])
        let foreign = TakeFiles.folder(t3)!.appendingPathComponent("projet.als")
        try! bytes(10).write(to: foreign)
        let floors: Set<String> = [A.path, B.path]
        check(Binner.plan([t1, t2], floors: floors).map(\.path) == [A.appendingPathComponent("À-jeter").path], "session entière : un seul dossier à la corbeille")
        check(Binner.plan([t2], floors: floors).map(\.path) == [TakeFiles.folder(t2)!.path], "un jour : son dossier seulement")
        let p = Binner.plan([t3], floors: floors).map(\.path)
        check(Set(p) == Set(t3.files + [Sheets.url(t3)!.path]), "prises voisines et fichiers étrangers épargnés")
        check(Binner.plan([t1, t2, t3, t4, x, y, big2], floors: floors).allSatisfy { $0.path != A.path }, "jamais le dossier des prises lui-même")
        check(Binner.run(Binner.plan([t1, t2], floors: floors)) == nil && !has(A.appendingPathComponent("À-jeter")), "mise à la corbeille")
        return ok ? 0 : 1
    }
}
