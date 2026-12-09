import Foundation

/// Fork: espacio libre real de un disco.
/// En discos exFAT/FAT/NTFS (los de Windows), macOS responde 0 a
/// `volumeAvailableCapacityForImportantUsage` aunque estén casi vacíos (medido: «NVMe 2TB», exFAT,
/// 1,5 TB libres → 0). Entonces Explorer mostraba «0 KB disponibles». Si esa clave da 0 o nada,
/// se usa `volumeAvailableCapacity`, que es lo que da `df`.
enum VolumeSpace {
    static func best(important: Int64?, available: Int?) -> Int64? {
        if let important, important > 0 { return important }
        if let available, available > 0 { return Int64(available) }
        return important ?? available.map(Int64.init)
    }

    static func available(at url: URL) -> Int64? {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ])
        return best(important: values?.volumeAvailableCapacityForImportantUsage, available: values?.volumeAvailableCapacity)
    }
}
