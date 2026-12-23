import AppKit
import SwiftUI

/// Fork: al retirar un disco se suelta todo lo que Explorer guardaba de él en memoria: iconos,
/// miniaturas, fotogramas de vídeo, tamaños de carpeta y carpetas leídas. Libera RAM y evita que otro
/// disco con el mismo nombre («NO NAME») enseñe las miniaturas del anterior.
/// `volumes.clearCaches` (apagado = se quedan hasta que falte memoria, como antes).
enum DiskCaches {
    static let key = "volumes.clearCaches"
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    @MainActor static func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
            guard UserDefaults.standard.bool(forKey: key),
                  let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { clear(under: url) }
        }
    }

    @MainActor static func clear(under disk: URL) {
        guard disk.path != "/" else { return }
        IconCache.clear(under: disk)
        ThumbnailService.shared.clear(under: disk)
        VideoFrames.clear(under: disk)
        FolderSizeService.shared.cancelAll(under: disk)
        FolderSizeService.shared.invalidateAll(under: disk)
        FolderMemoryStore.shared.discardAll(under: disk)
    }

    static func contains(_ path: String, in disk: URL) -> Bool {
        path == disk.path || path.hasPrefix(disk.path + "/")
    }
}

/// `NSCache` no deja recorrer lo que guarda: aquí se apuntan las claves de archivos en otros discos
/// («/Volumes/…») para poder quitar solo las del que se retira.
final class DiskKeyIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: String] = [:] // clave de la caché → ruta

    func note(_ key: NSString, path: String) {
        guard path.hasPrefix("/Volumes/") else { return }
        lock.withLock { keys[key as String] = path }
    }

    /// Claves de lo que había en ese disco; deja de recordarlas.
    func take(under disk: URL) -> [NSString] {
        lock.withLock {
            let found = keys.filter { DiskCaches.contains($0.value, in: disk) }.map(\.key)
            found.forEach { keys[$0] = nil }
            return found.map { $0 as NSString }
        }
    }
}

/// Ajustes → Archivos → Paneles, junto a «Intentos al expulsar».
struct DiskCachesToggle: View {
    @AppStorage(DiskCaches.key) private var clears = false

    var body: some View {
        Toggle(isOn: $clears) {
            Label("Forget a disk’s icons when it is removed", systemImage: "externaldrive.badge.minus")
            Text("Frees the icons, thumbnails, folder sizes and folders kept in memory for that disk. Off: they stay until memory is needed.")
        }
    }
}
