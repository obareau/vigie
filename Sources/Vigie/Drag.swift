import AppKit
import SwiftUI

/// Glisser une prise, une piste ou un mixage hors de Vigie : vers le Journal
/// d'AZA, le Finder, un DAW. On donne l'URL du fichier, jamais une copie :
/// c'est l'app qui reçoit qui décide de copier (AZA copie dans journal-media/).
enum Drag {
    static func provider(_ url: URL) -> NSItemProvider {
        NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
    }

    /// Ce qu'on glisse depuis une ligne du carnet : le dernier mixage exporté
    /// de la prise s'il y en a un, sinon sa première piste.
    static func takeFile(_ e: TakeEntry) -> URL? {
        let fm = FileManager.default
        if let dir = Exporter.folder(e),
           let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let mixes = items.filter { $0.lastPathComponent.hasPrefix(e.stem) && $0.deletingPathExtension().lastPathComponent.hasSuffix("_mix") }
            let date = { (u: URL) in (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
            if let last = mixes.max(by: { date($0) < date($1) }) { return last }
        }
        return e.urls.first { fm.fileExists(atPath: $0.path) }
    }
}

extension View {
    /// Rend la vue glissable comme le fichier `url` (rien si nil).
    @ViewBuilder func draggableFile(_ url: URL?) -> some View {
        if let url { self.onDrag { Drag.provider(url) } } else { self }
    }
}
