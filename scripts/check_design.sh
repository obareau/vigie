#!/bin/bash
# Vérifie les calculs de la platine et des étiquettes, sans ouvrir Vigie.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'SWIFT'
import Foundation
var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "✓ " : "✗ ") + what); if !ok { bad += 1 } }
let packs = stride(from: 0.0, through: 1, by: 0.1).map(DeckMath.pack)
check(zip(packs, packs.dropFirst()).allSatisfy { $0 < $1 } && packs[0] > 0.3 && packs[10] < 1, "bobine : grossit et reste dans sa joue")
func area(_ f: Double) -> Double { pow(DeckMath.pack(f), 2) + pow(DeckMath.pack(1 - f), 2) }
check(abs(area(0.3) - area(0)) < 1e-9, "bobines : la bande ne se perd pas")
check(DeckMath.needle(-120) == 0 && DeckMath.needle(3) == 1 && DeckMath.needle(-6) > DeckMath.needle(-12), "aiguille : bornée et croissante")
check(DeckMath.needle(-45) > 0.05 && DeckMath.needle(-20) > 0.4, "aiguille : décolle dès un son faible")
check(DeckMath.slices(4800, 1600).count == 3 && DeckMath.slices(4800, 1470).last == 4410..<4800 && DeckMath.slices(0, 1600).isEmpty, "aiguille : un bloc de lecture donne plusieurs images")
check(DeckMath.loudest([-10, -3, -20], among: [0, 2]) == 0 && DeckMath.loudest([-10], among: []) == nil, "vumètre : seulement les entrées armées")
check(Motif("Jam_A") == Motif("jam_a ") && Motif("Jam_A") != Motif("Jam_B"), "étiquette : stable pour une prise, différente d'une autre")
exit(bad == 0 ? 0 : 1)
SWIFT
swiftc "$HERE/Sources/Vigie/DeckMath.swift" "$HERE/Sources/Vigie/Motif.swift" "$T/main.swift" -o "$T/check"
"$T/check"
