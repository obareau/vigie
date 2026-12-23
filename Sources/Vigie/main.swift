import Foundation

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest") {
    exit(SelfTest.run(Array(args.dropFirst(i + 1)), auto: false))
}
if let i = args.firstIndex(of: "--selftest-auto") {
    exit(SelfTest.run(Array(args.dropFirst(i + 1)), auto: true))
}
if let i = args.firstIndex(of: "--selftest-retro") {
    exit(SelfTest.run(Array(args.dropFirst(i + 1)), auto: true, retro: true))
}
if let i = args.firstIndex(of: "--selftest-export") {
    exit(SelfTest.export(Array(args[(i + 1)...])))
}
if args.contains("--selftest-aza") {
    // Séances AZA récentes, comme dans le menu AZA de l'en-tête.
    guard let list = AZALink.recent() else { print("✗ AZA illisible : \(AZALink.dataURL.path)"); exit(1) }
    print("fichier : \(AZALink.dataURL.path)")
    for s in list { print("#\(s.id) · \(s.date) · \(s.label) → session « \(s.vigieName) »") }
    exit(0)
}
if let i = args.firstIndex(of: "--selftest-verify"), args.count > i + 2 {
    do { try Archive.verify(URL(fileURLWithPath: args[i + 1]), URL(fileURLWithPath: args[i + 2])); print("✓ identiques"); exit(0) }
    catch { print("✗ \(error.localizedDescription)"); exit(1) }
}
if let i = args.firstIndex(of: "--selftest-archive") {
    // Archive en FLAC les WAV donnés comme une prise (vérifiés, WAV à la corbeille).
    var e = TakeEntry()
    e.files = args[(i + 1)...].map { URL(fileURLWithPath: $0).path }
    let before = e.urls.reduce(Int64(0)) { $0 + Archive.size($1) }
    do {
        let r = try Archive.run(e)
        print(String(format: "✓ %d fichier(s) · %.1f Mo → %.1f Mo (%.0f %%)", r.files.count, Double(before) / 1e6,
                     Double(before - r.saved) / 1e6, Double(before - r.saved) / Double(max(before, 1)) * 100))
        r.files.forEach { print("  \($0)") }
        exit(0)
    } catch { print("✗ \(error.localizedDescription)"); exit(1) }
}
if let i = args.firstIndex(of: "--selftest-report") {
    exit(SelfTest.report(Array(args.dropFirst(i + 1))))
}
if let i = args.firstIndex(of: "--selftest-disks") {
    exit(SelfTest.disks(Array(args.dropFirst(i + 1))))
}
if let i = args.firstIndex(of: "--selftest-play") {
    exit(SelfTest.play(Array(args.dropFirst(i + 1))))
}
VigieApp.main()
