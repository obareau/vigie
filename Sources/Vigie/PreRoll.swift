import Foundation

/// Mémoire des dernières minutes de toutes les entrées, hors prise. Sert au
/// pré-roll (l'attaque avant le déclenchement) et au rattrapage (« garder ce
/// qui vient d'être joué »). Vidée à chaque début de prise : elle ne contient
/// que ce qui n'a pas déjà été enregistré. N'est touchée que par la file d'écriture.
final class PreRoll {
    let channels: Int
    let capacity: Int
    private var planes: [UnsafeMutablePointer<Float>]
    private var pos = 0
    private(set) var count = 0

    init(channels: Int, capacity: Int) {
        self.channels = channels
        self.capacity = capacity
        // Pas d'initialisation : la mémoire n'est réellement prise qu'au remplissage.
        planes = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: capacity) }
    }
    deinit { planes.forEach { $0.deallocate() } }

    func write(_ src: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, _ n: Int) {
        guard n > 0, n <= capacity else { return }
        let first = min(n, capacity - pos)
        for c in 0..<channels {
            guard let s = src[c] else { continue }
            (planes[c] + pos).update(from: s, count: first)
            if n > first { planes[c].update(from: s + first, count: n - first) }
        }
        pos = (pos + n) % capacity
        count = min(capacity, count + n)
    }

    /// Parcourt les `m` derniers échantillons, sans copie, en un ou deux
    /// morceaux continus (le tampon est circulaire). `skip` saute le début.
    func segments(last m: Int, skip: Int = 0,
                  _ body: (UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, Int) -> Void) {
        let m = min(m, count)
        let skip = min(max(0, skip), m)
        let len = m - skip
        guard len > 0 else { return }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: channels)
        defer { ptrs.deallocate() }
        let start = (pos - m + skip + capacity * 2) % capacity
        let first = min(len, capacity - start)
        for c in 0..<channels { ptrs[c] = planes[c] + start }
        body(ptrs, first)
        if len > first {
            for c in 0..<channels { ptrs[c] = planes[c] }
            body(ptrs, len - first)
        }
    }

    func clear() { count = 0 }
}
