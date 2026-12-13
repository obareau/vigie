// Icône Vigie : fond noir, œil de veille orange (anneau + point REC).
import AppKit
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let orange = NSColor(red: 0xF9 / 255, green: 0x73 / 255, blue: 0x16 / 255, alpha: 1)
NSColor(white: 0.04, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 180, yRadius: 180).fill()
orange.setStroke()
let ring = NSBezierPath(ovalIn: NSRect(x: 252, y: 252, width: 520, height: 520))
ring.lineWidth = 34
ring.stroke()
orange.setFill()
NSBezierPath(ovalIn: NSRect(x: 402, y: 402, width: 220, height: 220)).fill()
// graduations de vumètre sous l'œil
NSColor(white: 0.95, alpha: 1).setFill()
for i in 0..<9 {
    let h = CGFloat(18 + i * 7)
    NSBezierPath(rect: NSRect(x: 300 + CGFloat(i) * 48, y: 170, width: 22, height: h)).fill()
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
