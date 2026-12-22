import SwiftUI

/// Une prise = une cassette : étiquette tramée tirée de son nom, orange pour
/// un favori. Les moyeux tournent et la bande passe pendant la lecture.
struct Cassette: View {
    let title: String
    let line: String
    let seed: String
    var star = false
    var progress = 0.0       // 0…1
    var angle = 0.0          // degrés

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = g.size.height, r = H * 0.105
            let y = H * 0.575, xs = [W * 0.32, W * 0.68]
            ZStack {
                CassetteShell(title: title, line: line, seed: seed, star: star).equatable()
                // Fenêtre : la bande passe d'un moyeu à l'autre.
                Canvas { ctx, _ in
                    let win = Path(roundedRect: CGRect(x: W * 0.21, y: y - H * 0.135, width: W * 0.58, height: H * 0.27), cornerRadius: H * 0.135)
                    ctx.fill(win, with: .color(Theme.bg))
                    ctx.clip(to: win)
                    for (x, f) in zip(xs, [1 - progress, progress]) {
                        let p = r * 1.15 + (H * 0.30 - r * 1.15) * max(0, min(1, f)).squareRoot()
                        ctx.fill(Path(ellipseIn: CGRect(x: x - p, y: y - p, width: 2 * p, height: 2 * p)), with: .color(Color(hex: 0x4A3226)))
                    }
                }
                ForEach(0..<2, id: \.self) { i in
                    Hub().equatable().frame(width: 2 * r, height: 2 * r).rotationEffect(.degrees(-angle)).position(x: xs[i], y: y)
                }
            }
        }
        .aspectRatio(1.58, contentMode: .fit)
    }

    private struct Hub: View, Equatable {
        var body: some View {
            Canvas { ctx, size in
                let R = size.width / 2
                var p = Path(ellipseIn: CGRect(x: 0, y: 0, width: 2 * R, height: 2 * R))
                p.addPath(Path(ellipseIn: CGRect(x: R * 0.35, y: R * 0.35, width: R * 1.3, height: R * 1.3)))
                ctx.fill(p, with: .color(Theme.ink), style: FillStyle(eoFill: true))
                for k in 0..<6 {
                    let a = Double(k) * .pi / 3
                    var t = Path()
                    t.move(to: CGPoint(x: R + cos(a) * R * 0.75, y: R + sin(a) * R * 0.75))
                    t.addLine(to: CGPoint(x: R + cos(a) * R * 0.36, y: R + sin(a) * R * 0.36))
                    ctx.stroke(t, with: .color(Theme.ink), lineWidth: max(1.5, R * 0.18))
                }
            }
        }
    }
}

/// Coque et étiquette, redessinées seulement quand la prise change.
private struct CassetteShell: View, Equatable {
    let title: String
    let line: String
    let seed: String
    let star: Bool

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height, cream = Color(hex: 0xE8E4DC)
            let shell = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: H * 0.055)
            ctx.fill(shell, with: .color(Color(hex: 0x262422)))
            ctx.stroke(shell, with: .color(.white.opacity(0.2)), lineWidth: 1)
            let label = CGRect(x: W * 0.06, y: H * 0.07, width: W * 0.88, height: H * 0.69)
            CassetteArt.motif(ctx, label, seed: seed, paper: star ? Theme.accent : cream, cell: 3)
            let head = CGRect(x: label.minX, y: label.minY, width: label.width, height: H * 0.27)
            ctx.fill(Path(head), with: .color(cream))
            var text = ctx
            text.clip(to: Path(head.insetBy(dx: 5, dy: 0)))
            text.draw(Text(title).font(Theme.mono(H * 0.095, .bold)).foregroundColor(Theme.bg),
                      at: CGPoint(x: head.minX + 7, y: head.minY + H * 0.085), anchor: .leading)
            text.draw(Text(line).font(Theme.mono(H * 0.07)).foregroundColor(Theme.bg.opacity(0.7)),
                      at: CGPoint(x: head.minX + 7, y: head.minY + H * 0.195), anchor: .leading)
            // Bas de coque et vis.
            var foot = Path()
            foot.move(to: CGPoint(x: W * 0.24, y: H)); foot.addLine(to: CGPoint(x: W * 0.28, y: H * 0.82))
            foot.addLine(to: CGPoint(x: W * 0.72, y: H * 0.82)); foot.addLine(to: CGPoint(x: W * 0.76, y: H))
            ctx.stroke(foot, with: .color(.white.opacity(0.22)), lineWidth: 1)
            for x in [0.36, 0.64] {
                ctx.fill(Path(ellipseIn: CGRect(x: W * x - 3, y: H * 0.90 - 3, width: 6, height: 6)), with: .color(Theme.bg))
            }
            for x in [0.03, 0.97] {
                for y in [0.05, 0.95] {
                    ctx.fill(Path(ellipseIn: CGRect(x: W * x - 1.5, y: H * y - 1.5, width: 3, height: 3)), with: .color(.white.opacity(0.35)))
                }
            }
        }
    }
}

/// La même cassette, en tout petit, pour une ligne du carnet.
struct MiniCassette: View, Equatable {
    let seed: String
    let star: Bool

    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2.5), with: .color(Color(hex: 0x3A3735)))
            CassetteArt.motif(ctx, CGRect(x: 3, y: 3, width: W - 6, height: H - 10), seed: seed,
                              paper: star ? Theme.accent : Color(hex: 0xE8E4DC), cell: 2)
            ctx.fill(Path(roundedRect: CGRect(x: W * 0.24, y: H * 0.36, width: W * 0.52, height: 8), cornerRadius: 4), with: .color(Theme.bg))
            for x in [0.36, 0.64] {
                ctx.fill(Path(ellipseIn: CGRect(x: W * x - 2, y: H * 0.36 + 2, width: 4, height: 4)), with: .color(Theme.ink))
            }
        }
        .accessibilityHidden(true)
    }
}

private enum CassetteArt {
    static func motif(_ ctx: GraphicsContext, _ r: CGRect, seed: String, paper: Color, cell: CGFloat) {
        ctx.fill(Path(r), with: .color(paper))
        var c = ctx
        c.clip(to: Path(r))
        let m = Motif(seed), cols = max(1, Int((r.width / cell).rounded(.up))), rows = max(1, Int((r.height / cell).rounded(.up)))
        var p = Path()
        for y in 0..<rows {
            for x in 0..<cols where m.dot(x, y, of: cols, rows) {
                p.addRect(CGRect(x: r.minX + CGFloat(x) * cell, y: r.minY + CGFloat(y) * cell, width: cell, height: cell))
            }
        }
        c.fill(p, with: .color(Theme.bg), style: FillStyle(antialiased: false))
    }
}
