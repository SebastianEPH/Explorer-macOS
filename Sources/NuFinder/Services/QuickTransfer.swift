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
                at: url, includingPropertiesForKeys: Array(keys), options: [] // también lo de dentro de .app y fototecas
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

    // MARK: Reemplazar como Windows

    /// Ajustes → Archivos → Abrir y borrar. Apagado = original (lo que había en el destino va a la
    /// Papelera de ese disco, entero, y sigue ocupando espacio).
    static let windowsReplaceKey = "transfer.windowsReplace"
    nonisolated static var windowsReplace: Bool { UserDefaults.standard.bool(forKey: windowsReplaceKey) }

    /// Un error a mitad de una fusión: lo que ya había en el destino nunca se borra.
    struct MergeError: LocalizedError {
        let underlying: Error
        var errorDescription: String? { underlying.localizedDescription }
    }

    /// Todo llegó al destino, pero el original no se deja borrar (p. ej. un disco NTFS, que macOS solo lee).
    struct OriginalNotDeleted: LocalizedError {
        let name: String
        let underlying: Error
        var errorDescription: String? {
            String(localized: "“\(name)” was copied, but the original couldn’t be deleted: \(underlying.localizedDescription)")
        }
    }

    /// Tras copiar entera la carpeta al otro disco, quita lo que quede del original.
    nonisolated static func removeOriginal(_ source: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        do { try removeEvenIfLocked(source) } catch { throw OriginalNotDeleted(name: source.lastPathComponent, underlying: error) }
    }

    /// Mueve o copia `source` a `target`. Si `target` ya existe (se eligió «Reemplazar»):
    /// carpeta sobre carpeta = se juntan (lo del destino que no viene en el origen se queda) y cada
    /// archivo con el mismo nombre se sustituye; archivo sobre archivo = se sustituye. Nunca quedan
    /// dos copias ni nada en la Papelera.
    nonisolated static func transfer(source: URL, target: URL, move: Bool, control: TransferControl,
                                     progress: @escaping @Sendable (Int64) -> Void) throws {
        guard windowsReplace, FileManager.default.fileExists(atPath: target.path) else {
            try ChunkedFileCopier.transfer(source: source, target: target, move: move, control: control, progress: progress)
            return
        }
        do {
            try merge(source, into: target, move: move, control: control, progress: progress)
        } catch {
            throw isCancel(error) || error is OriginalNotDeleted ? error : MergeError(underlying: error)
        }
    }

    private nonisolated static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isPackage != true && values?.isSymbolicLink != true
    }

    private nonisolated static func merge(_ source: URL, into target: URL, move: Bool, control: TransferControl,
                                          progress: @escaping @Sendable (Int64) -> Void) throws {
        try control.checkpoint()
        let exists = FileManager.default.fileExists(atPath: target.path)
        if !exists {
            try ChunkedFileCopier.transfer(source: source, target: target, move: move, control: control, progress: progress)
            return
        }
        if isFolder(source) && isFolder(target) {
            let children = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            for child in children {
                try merge(child, into: target.appendingPathComponent(child.lastPathComponent),
                          move: move, control: control, progress: progress)
            }
            if move, ((try? FileManager.default.contentsOfDirectory(atPath: source.path)) ?? ["?"]).isEmpty {
                try? FileManager.default.removeItem(at: source)
            }
            return
        }
        // Mismo nombre: se trae al lado con un nombre temporal y se cambia por el viejo de golpe. Entre discos se
        // copia entero antes de tocar el original: si se cancela o falla (también dentro de una .app), sigue ahí.
        let parent = target.deletingLastPathComponent()
        let renames = isRename(source, into: parent, move: move)
        let temporary = parent.appendingPathComponent(".explorer-replace-\(UUID().uuidString)") // sin el nombre: con uno largo no cabía
        do {
            try ChunkedFileCopier.transfer(source: source, target: temporary, move: renames, control: control, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        let wasLocked = isLocked(temporary) || isLocked(target)
        setLocked(temporary, false); setLocked(target, false)
        do { _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary) } catch {
            if renames { try? FileManager.default.moveItem(at: temporary, to: source) } // vuelve a su sitio
            else { try? FileManager.default.removeItem(at: temporary) }
            throw error
        }
        if wasLocked { setLocked(target, true) }
        if move && !renames { try removeOriginal(source) }
    }

    // MARK: Archivos bloqueados

    /// Fork: en discos exFAT/FAT el «solo lectura» de Windows llega a macOS como bloqueado (`uchg`),
    /// y un archivo bloqueado no se puede mover, renombrar ni borrar («no tienes permiso para acceder
    /// a “24”», con los objetos de `.git`). Windows sí los mueve: se desbloquea, se mueve y se vuelve a
    /// bloquear en el destino.
    nonisolated static func isLocked(_ url: URL) -> Bool {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true
    }

    nonisolated static func setLocked(_ url: URL, _ locked: Bool) {
        var values = URLResourceValues()
        values.isUserImmutable = locked
        var u = URL(fileURLWithPath: url.path)
        try? u.setResourceValues(values)
    }

    /// Ejecuta `body` con `urls` desbloqueados; si alguno lo estaba, `relock` queda bloqueado al final.
    nonisolated static func unlocking<T>(_ urls: [URL], relock: URL?, _ body: () throws -> T) rethrows -> T {
        let locked = urls.filter(isLocked)
        locked.forEach { setLocked($0, false) }
        do {
            let result = try body()
            if !locked.isEmpty, let relock { setLocked(relock, true) }
            return result
        } catch {
            locked.forEach { setLocked($0, true) } // falló: todo como estaba
            throw error
        }
    }

    /// Borra aunque haya archivos bloqueados dentro (solo se usa con lo que ya se copió al destino).
    nonisolated static func removeEvenIfLocked(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url); return } catch {
            if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isUserImmutableKey]) {
                for case let child as URL in e where isLocked(child) { setLocked(child, false) }
            }
            if isLocked(url) { setLocked(url, false) }
            try FileManager.default.removeItem(at: url)
        }
    }
}
