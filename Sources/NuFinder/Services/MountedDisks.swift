import Foundation

/// Fork: qué discos están conectados de verdad y cuáles se pueden expulsar.
///
/// Al quitar un disco, macOS lo sigue dando unos instantes en `mountedVolumeURLs`, pero su ruta
/// («/Volumes/USB») ya es una carpeta normal del disco de arranque: al pedirle nombre y espacio
/// responde con los del disco interno, y salía «2TB SSD Internal» dos veces, la segunda sin botón
/// de expulsar. Aquí se pregunta al sistema qué hay montado justo en esa ruta.
enum MountedDisks {
    /// `true` si hay un disco montado exactamente en `url` (no una carpeta de otro disco).
    static func isMounted(_ url: URL) -> Bool {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return false }
        let mountPoint = withUnsafeBytes(of: info.f_mntonname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return mountPoint == url.path
    }

    /// Externo = macOS dice que no es interno (los SSD portátiles pueden no figurar como «expulsables»).
    static func isExternal(_ url: URL) -> Bool {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.volumeIsInternalKey]))?.volumeIsInternal == false
    }

    /// Botón de expulsar: en todo lo externo, extraíble o expulsable; nunca en el disco de arranque.
    static func canEject(path: String, isEjectable: Bool, isRemovable: Bool, isExternal: Bool) -> Bool {
        path != "/" && (isEjectable || isRemovable || isExternal)
    }
}
