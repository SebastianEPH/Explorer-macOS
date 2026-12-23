import Foundation

@MainActor
final class FolderSizeService: ObservableObject {
    static let shared = FolderSizeService()

    struct Entry {
        let bytes: Int64
        let modified: Date?
    }

    @Published private(set) var entries: [URL: Entry] = [:]
    @Published private(set) var calculating: Set<URL> = []

    private init() {}

    func size(for item: FileItem) -> Int64? {
        guard let entry = entries[item.url], entry.modified == item.modified else { return nil }
        return entry.bytes
    }

    func calculate(_ item: FileItem) {
        guard item.isDirectory, size(for: item) == nil, !calculating.contains(item.url) else { return }
        calculating.insert(item.url)
        let url = item.url
        let modified = item.modified
        // Fork: cola propia (máx. 2 a la vez, cancelable) para no bloquear la apertura de carpetas.
        FolderSizeQueue.shared.calculate(url) { [weak self] bytes in
            self?.entries[url] = Entry(bytes: bytes, modified: modified)
            self?.calculating.remove(url)
        }
    }

    /// Fork: deja de calcular una carpeta que ya no se ve.
    func cancel(_ item: FileItem) {
        guard calculating.contains(item.url) else { return }
        FolderSizeQueue.shared.cancel(item.url)
        calculating.remove(item.url)
    }

    /// Fork: deja de calcular todo lo que hay dentro de `root` (antes de expulsar un disco).
    func cancelAll(under root: URL) {
        let prefix = root.standardizedFileURL.path
        FolderSizeQueue.shared.cancelAll(under: root)
        calculating = calculating.filter { !$0.standardizedFileURL.path.hasPrefix(prefix) }
    }

    /// Fork: olvida los tamaños de un disco retirado.
    func invalidateAll(under disk: URL) {
        let kept = entries.filter { !DiskCaches.contains($0.key.path, in: disk) }
        if kept.count != entries.count { entries = kept }
    }

    func invalidateAll() { entries = [:] } // Fork: `CacheCleanup`

    func invalidate(_ url: URL) {
        entries[url] = nil
    }
}
