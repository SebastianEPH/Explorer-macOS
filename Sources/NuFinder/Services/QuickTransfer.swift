import Foundation

/// Fork: mover y copiar sin esperas.
/// El original, antes de mostrar la ventana de la operación, recorría todos los archivos de todas
/// las carpetas para sumar su tamaño (y otra vez por cada carpeta, y otra al mover). Con varias
/// carpetas grandes eso era ~1 minuto sin ver nada, y no se podía cancelar. Ahora la ventana sale
/// al instante, la suma va en segundo plano y se detiene al cancelar, y mover dentro del mismo
/// disco (un simple cambio de nombre, instantáneo) no cuenta nada.
enum QuickTransfer {
    /// Mover en el mismo disco = cambiar de sitio el nombre: no hace falta contar bytes.
    nonisolated static func isRename(_ source: URL, into destination: URL, move: Bool) -> Bool {
        guard move else { return false }
        let a = try? source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let b = try? destination.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        guard let a, let b else { return false }
        return a.isEqual(b)
    }

    /// Bytes a copiar; se para en cuanto `isCancelled` dice que sí. Lo que se mueve por nombre cuenta 0.
    nonisolated static func totalBytes(of sources: [URL], destination: URL, move: Bool,
                                       isCancelled: () -> Bool) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        var total: Int64 = 0
        for url in sources where !isRename(url, into: destination, move: move) {
            if isCancelled() { return total }
            if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            } else if let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants]
            ) {
                var seen = 0
                for case let child as URL in enumerator {
                    seen += 1
                    if seen % 500 == 0 && isCancelled() { return total }
                    if let values = try? child.resourceValues(forKeys: keys), values.isRegularFile == true {
                        total += Int64(values.fileSize ?? 0)
                    }
                }
            }
        }
        return total
    }

    /// Fork: el error que lanza `TransferControl` al pulsar Cancelar.
    nonisolated static func isCancel(_ error: Error) -> Bool {
        (error as? CocoaError)?.code == .userCancelled
    }
}
