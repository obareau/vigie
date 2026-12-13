import SwiftUI

/// Charte Robōtariis : fond #0A0A0A, blanc #F2F2F2, un seul accent orange
/// #F97316, gris de structure #2E2E2E / #484848, Menlo partout.
enum Theme {
    static let bg = Color(hex: 0x0A0A0A)
    static let ink = Color(hex: 0xF2F2F2)
    static let accent = Color(hex: 0xF97316)
    static let line = Color(hex: 0x2E2E2E)
    static let dim = Color(hex: 0x484848)
    static let panel = Color(hex: 0x111111)
    static let muted = Color(hex: 0xF2F2F2).opacity(0.5)
    /// Seule exception à l'accent unique : l'alarme de saturation.
    static let alarm = Color(hex: 0xEF4444)

    static func mono(_ size: CGFloat = 11, _ weight: Font.Weight = .regular) -> Font {
        .custom("Menlo", size: size).weight(weight)
    }
    static func spaced(_ s: String) -> String { s.uppercased().map(String.init).joined(separator: " ") }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

struct Rule: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

struct Caption: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(Theme.spaced(text)).font(Theme.mono(9)).foregroundColor(Theme.muted) }
}

struct FlatButton: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.mono(10, .bold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundColor(active ? Theme.bg : Theme.ink)
            .background(active ? Theme.accent : (configuration.isPressed ? Theme.dim : Theme.panel))
            .overlay(Rectangle().stroke(active ? Theme.accent : Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// Onde en barres symétriques. `values` : crêtes linéaires (isLinear) ou
/// niveaux déjà ramenés à 0…1. Réduite à la largeur disponible par maximum.
struct WaveCanvas: View {
    let values: [Float]
    var isLinear = true
    var color = Theme.ink.opacity(0.8)
    var played: Double? = nil            // 0…1 : partie déjà lue, en orange
    var thresholdDB: Double? = nil
    var bar: CGFloat = 2
    var markers: [Double] = []           // positions 0…1

    var body: some View {
        Canvas { ctx, size in
            let cols = max(1, Int(size.width / bar))
            let mid = size.height / 2
            if let t = thresholdDB {
                let h = CGFloat(max(0, min(1, (t + 60) / 60))) * mid
                for y in [mid - h, mid + h] {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Theme.accent.opacity(0.55)))
                }
            }
            guard !values.isEmpty else {
                ctx.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: 1)), with: .color(Theme.dim))
                return
            }
            let n = values.count
            let shown = min(cols, n)
            let w = size.width / CGFloat(shown)
            for c in 0..<shown {
                let lo = c * n / shown, hi = max(lo + 1, (c + 1) * n / shown)
                var m: Float = 0
                for i in lo..<hi where values[i] > m { m = values[i] }
                let level = CGFloat(isLinear ? Wave.level(m) : m)
                let h = max(1, level * mid)
                let x = CGFloat(c) * w
                let past = played.map { Double(c) / Double(shown) < $0 } ?? false
                ctx.fill(Path(CGRect(x: x, y: mid - h, width: max(1, w - 0.5), height: h * 2)),
                         with: .color(past ? Theme.accent : color))
            }
            for m in markers where m >= 0 && m <= 1 {
                let x = CGFloat(m) * size.width
                ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1.5, height: size.height)), with: .color(Theme.accent))
                var tri = Path()
                tri.move(to: CGPoint(x: x - 4, y: 0)); tri.addLine(to: CGPoint(x: x + 4, y: 0)); tri.addLine(to: CGPoint(x: x, y: 5))
                ctx.fill(tri, with: .color(Theme.accent))
            }
        }
    }
}

/// Petit réglage « −  5 s  + ».
struct Nudge: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Caption(label)
            HStack(spacing: 0) {
                Button("−") { value = max(range.lowerBound, value - step) }.buttonStyle(FlatButton())
                Text(format(value)).font(Theme.mono(10, .bold)).frame(width: 50)
                    .padding(.vertical, 5).background(Theme.panel)
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                Button("+") { value = min(range.upperBound, value + step) }.buttonStyle(FlatButton())
            }
        }
    }
}
