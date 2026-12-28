import AppKit

/// Ce qui vient d'être copié. Gardé en mémoire seulement : rien n'est écrit sur le disque, rien ne sort du Mac,
/// et tout s'oublie quand Lucarne se ferme.
struct ClipItem: Identifiable {
    enum Content {
        case text(String)
        case image(NSImage, Data)
        case files([URL])
    }
    let id = UUID()
    let content: Content

    /// Deux copies identiques n'en font qu'une.
    var key: String {
        switch content {
        case .text(let text): return "t" + text
        case .image(_, let data): return "i\(data.count)-\(data.prefix(4096).hashValue)"
        case .files(let files): return "f" + files.map(\.path).joined(separator: "\n")
        }
    }

    /// Une couleur écrite en hexadécimal, à montrer telle quelle.
    var color: RGB? {
        guard case .text(let text) = content else { return nil }
        return Clip.color(text)
    }

    var symbol: String {
        switch content {
        case .text(let text): return Clip.link(text) == nil ? "text.alignleft" : "link"
        case .image: return "photo"
        case .files: return "doc.fill"
        }
    }

    var title: String {
        switch content {
        case .text(let text): return Clip.line(text)
        case .image(let image, _): return "Image \(Int(image.size.width)) × \(Int(image.size.height))"
        case .files(let files): return files.count == 1 ? files[0].lastPathComponent : "\(files.count) fichiers"
        }
    }
}

@MainActor
final class ClipboardWatcher {
    static let limit = 12
    private(set) var items: [ClipItem] = [] { didSet { changed() } }
    var changed: () -> Void = {}
    /// L'écran est éteint : inutile de regarder.
    var resting: () -> Bool = { false }
    var pause: () -> Double = { 0.8 }
    private let board: NSPasteboard
    private var seen = 0
    private var task: Task<Void, Never>?

    init(board: NSPasteboard = .general) { self.board = board }

    var running: Bool { task != nil }

    func start() {
        guard task == nil else { return }
        seen = board.changeCount      // ce qui a été copié avant ne nous regarde pas
        task = Task { [weak self] in
            while !Task.isCancelled {
                let wait = self?.pause() ?? 1
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait / 4))
                guard let self = self, !Task.isCancelled else { return }
                if !self.resting() { self.look() }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        items = []
    }

    func clear() { items = [] }

    func look() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let kinds = (board.types ?? []).map(\.rawValue)
        // Les gestionnaires de mots de passe marquent ce qu'ils copient : on n'y touche pas.
        guard !Clip.secret(kinds), let found = read() else { return }
        let key = found.key
        // Les images pèsent lourd : les plus anciennes partent d'abord.
        var room = 160_000_000
        items = ([found] + items.filter { $0.key != key }).prefix(Self.limit).filter { item in
            guard case .image(_, let data) = item.content else { return true }
            room -= data.count
            return room > 0
        }
    }

    private func read() -> ClipItem? {
        let onlyFiles: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let files = board.readObjects(forClasses: [NSURL.self], options: onlyFiles) as? [URL], !files.isEmpty {
            return ClipItem(content: .files(files))
        }
        if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text.utf8.count < 400_000 ? ClipItem(content: .text(text)) : nil
        }
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff), data.count < 70_000_000, let image = NSImage(data: data) {
            return ClipItem(content: .image(image, data))
        }
        return nil
    }

    /// Remet cet élément dans le presse-papiers, en tête de liste.
    func copy(_ item: ClipItem) {
        board.clearContents()
        switch item.content {
        case .text(let text): board.setString(text, forType: .string)
        case .image(let image, _): board.writeObjects([image])
        case .files(let files): board.writeObjects(files as [NSURL])
        }
        seen = board.changeCount
        items = [item] + items.filter { $0.id != item.id }
    }
}
