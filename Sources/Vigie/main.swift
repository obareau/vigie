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
if let i = args.firstIndex(of: "--selftest-play") {
    exit(SelfTest.play(Array(args.dropFirst(i + 1))))
}
VigieApp.main()
