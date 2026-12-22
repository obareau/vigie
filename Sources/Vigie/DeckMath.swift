import Foundation

/// Géométrie de la platine, sans dessin : vérifiée par `scripts/check_design.sh`.
enum DeckMath {
    /// Une bobine pleine dure 90 minutes, puis on en remet une.
    static let reel = 5400.0

    /// Rayon (0…1) de la bande enroulée, à surface de bande constante.
    static func pack(_ f: Double) -> Double {
        let lo = 0.36, hi = 0.92
        return (lo * lo + max(0, min(1, f)) * (hi * hi - lo * lo)).squareRoot()
    }

    /// Place de l'aiguille (0…1) pour un niveau en dBFS : −60 à gauche, 0 à droite.
    /// Le haut de l'échelle est étalé, c'est là qu'on règle son gain, mais
    /// l'aiguille décolle déjà sur un son faible.
    static func needle(_ db: Double) -> Double {
        pow(max(0, min(1, (db + 60) / 60)), 1.8)
    }

    /// Crêtes d'un bloc de lecture, découpé en tranches de `slice` échantillons :
    /// l'aiguille avance à chaque image, pas une fois par bloc.
    static func slices(_ count: Int, _ slice: Int) -> [Range<Int>] {
        stride(from: 0, to: count, by: max(1, slice)).map { $0..<min(count, $0 + max(1, slice)) }
    }

    /// Entrée la plus forte parmi celles qui sont armées.
    static func loudest(_ levels: [Float], among chans: [Int]) -> Int? {
        chans.filter { $0 < levels.count }.max { levels[$0] < levels[$1] }
    }
}
