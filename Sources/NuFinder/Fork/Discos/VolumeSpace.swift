import Foundation

/// Fork: espacio libre real de un disco.
/// En discos exFAT/FAT/NTFS (los de Windows), macOS responde 0 a
/// `volumeAvailableCapacityForImportantUsage` aunque estén casi vacíos (medido: «NVMe 2TB», exFAT,
/// 1,5 TB libres → 0). Entonces Explorer mostraba «0 KB disponibles». Si esa clave da 0 o nada,
/// se usa `volumeAvailableCapacity`, que es lo que da `df`.
enum VolumeSpace {
    static func forget() { lock.withLock { known.removeAll() } }

    static func best(important: Int64?, available: Int?) -> Int64? {
        if let important, important > 0 { return important }
        if let available, available > 0 { return Int64(available) }
        return important ?? available.map(Int64.init)
    }

    /// Preguntarlo a macOS cuesta ~25 ms y la barra de estado lo pedía en cada redibujo: se guarda unos
    /// segundos. `DiskSpaceWatch` pregunta de verdad (`fresh`) y así lo guardado no se queda viejo.
    static func available(at url: URL, fresh: Bool = false, now: Date = Date(), read: (URL) -> Int64? = ask) -> Int64? {
        if !fresh, let known = lock.withLock({ known[url.path] }), now.timeIntervalSince(known.read) < 3 { return known.free }
        let free = read(url)
        lock.withLock { self.known[url.path] = (free, now) }
        return free
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: (free: Int64?, read: Date)] = [:]

    static func ask(_ url: URL) -> Int64? {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        return best(important: values?.volumeAvailableCapacityForImportantUsage, available: values?.volumeAvailableCapacity)
    }
}
