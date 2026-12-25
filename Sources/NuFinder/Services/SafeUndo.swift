import Foundation

/// Fork: deshacer (⌘Z) sin perder nada. El original borraba para siempre lo que se había creado o
/// copiado, aunque ya tuviera cosas dentro, y al deshacer una copia que se había juntado con otra
/// carpeta («Reemplazar») se llevaba también lo que ya estaba en el destino. Ahora solo se borra lo
/// que sigue vacío; lo demás va a la Papelera, y lo que se juntó no se toca y se explica.
enum SafeUndo {
    /// Mandar a la Papelera; se sustituye en pruebas (nunca la Papelera real).
    nonisolated(unsafe) static var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// ¿Se puede borrar sin perder nada? Enlaces, alias, archivos de 0 bytes y carpetas vacías.
    static func holdsNothing(_ url: URL) -> Bool {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(
            forKeys: [.isSymbolicLinkKey, .isAliasFileKey, .isDirectoryKey, .fileSizeKey])
        guard let values else { return false }
        if values.isSymbolicLink == true || values.isAliasFile == true { return true }
        if values.isDirectory == true {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
            return names.allSatisfy { $0 == ".DS_Store" }
        }
        return values.fileSize == 0
    }

    /// Quita algo creado por Explorer. Si no se puede mandar a la Papelera, se queda donde está.
    static func discard(_ url: URL) throws {
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else { return } // ya no está
        if holdsNothing(url) { try FileManager.default.removeItem(at: url) } else { try trash(url) }
    }

    /// Deshace una copia o un movimiento. Devuelve lo que no se pudo deshacer, ya redactado.
    static func revert(_ results: [FileTransferResult]) -> String? {
        var problems: [String] = []
        for result in results.reversed() {
            let name = result.destination.lastPathComponent
            if result.replaced {
                problems.append(String(localized: "“\(name)” replaced or was merged with an item that was already there, so it stays as it is."))
                continue
            }
            do {
                if result.wasMove {
                    try FileOperationManager.transfer(source: result.destination, target: result.source, move: true)
                } else {
                    try discard(result.destination)
                }
            } catch { problems.append("“\(name)”: \(error.localizedDescription)") }
        }
        guard !problems.isEmpty else { return nil }
        return String(localized: "Some changes couldn’t be undone.") + "\n" + problems.prefix(5).joined(separator: "\n")
    }

    /// Renombra varios a la vez pasando por nombres temporales, así valen los intercambios (a↔b).
    static func rename(_ pairs: [(from: URL, to: URL)]) {
        let staged = pairs.compactMap { pair -> (temporary: URL, pair: (from: URL, to: URL))? in
            let temporary = pair.from.deletingLastPathComponent().appendingPathComponent(".freeloader-rename-\(UUID().uuidString)")
            guard (try? FileManager.default.moveItem(at: pair.from, to: temporary)) != nil else { return nil }
            return (temporary, pair)
        }
        for item in staged where (try? FileManager.default.moveItem(at: item.temporary, to: item.pair.to)) == nil {
            try? FileManager.default.moveItem(at: item.temporary, to: item.pair.from) // no se pudo: como estaba
        }
    }
}

extension BrowserModel {
    /// Enganche de «deshacer» de todo lo que crea Explorer (carpetas, archivos, zips, enlaces, duplicados).
    func undoCreation(_ urls: [URL]) {
        for url in urls {
            do { try SafeUndo.discard(url) } catch { errorMessage = error.localizedDescription }
        }
        reload()
    }

    /// Enganche de «deshacer» una copia o un movimiento (en segundo plano: entre discos puede tardar).
    func undoTransfer(_ results: [FileTransferResult]) {
        Task {
            let problem = await BackgroundWork.run { SafeUndo.revert(results) }
            if let problem { errorMessage = problem }
            reload()
        }
    }
}

/// Fork: cambiar solo mayúsculas («foto» → «Foto»). En discos que no las distinguen (lo normal en Mac)
/// el nombre nuevo «ya existe»: es el mismo archivo, y el original no dejaba renombrarlo.
enum CaseRename {
    static func isSameItem(_ url: URL, _ target: URL) -> Bool {
        guard url.path.compare(target.path, options: .caseInsensitive) == .orderedSame else { return false }
        var a = stat(), b = stat()
        return lstat(url.path, &a) == 0 && lstat(target.path, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    static func move(_ url: URL, to target: URL) throws {
        guard isSameItem(url, target) else { try FileManager.default.moveItem(at: url, to: target); return }
        guard Darwin.rename(url.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
