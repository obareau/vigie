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
if let i = args.firstIndex(of: "--selftest-play") {
    exit(SelfTest.play(Array(args.dropFirst(i + 1))))
}
VigieApp.main()
