import AppKit
import QuickLookThumbnailing

/// Aperçus des fichiers, fabriqués en arrière-plan pour ne jamais figer l'encoche.
@MainActor
final class Thumbnails: ObservableObject {
    @Published private var images: [URL: NSImage] = [:]
    private var asked: Set<URL> = []

    func image(_ url: URL) -> NSImage? {
        if !asked.contains(url) {
            asked.insert(url)
            load(url)
        }
        return images[url]
    }

    private func load(_ url: URL) {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 64, height: 64), scale: 2, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] found, _ in
            guard let self = self, let image = found?.nsImage else { return }
            Task { @MainActor in self.images[url] = image }
        }
    }
}
