import AppKit

/// Fork: borrar en la Papelera (para siempre o «Vaciar») bloqueaba la ventana y la lista no cambiaba
/// hasta el final. Ahora se borra en segundo plano y cada elemento desaparece de la lista en cuanto
/// se borra, como en Windows. Es un arreglo: sin ajuste.
enum LiveDelete {
    /// Borrado de un elemento; se sustituye en pruebas.
    nonisolated(unsafe) static var remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    /// Borra `urls` uno a uno; quita cada uno de las ventanas que lo muestran. Devuelve el primer error.
    @MainActor
    static func run(_ urls: [URL], models: [BrowserModel],
                    remove: @escaping @Sendable (URL) throws -> Void = LiveDelete.remove,
                    asAdmin: @escaping @Sendable ([URL]) -> String? = TrashAdminDelete.runAsAdmin,
                    force: Bool = TrashAdminDelete.isOn()) async -> String? {
        var firstError: String?
        var stuck: [URL] = []
        for url in urls {
            let error: String? = await Task.detached(priority: .userInitiated) {
                do { try remove(url); return nil } catch {
                    // Bloqueado o de solo lectura: se desbloquea y se reintenta (`TrashAdminDelete`).
                    guard force, (try? TrashAdminDelete.unlockAndRemove(url)) != nil else { return error.localizedDescription }
                    return nil
                }
            }.value
            if let error {
                if force { stuck.append(url) } else if firstError == nil { firstError = error }
                continue
            }
            forget(url, in: models)
        }
        if !stuck.isEmpty {
            // Lo que sigue sin poder borrarse: como administrador, todo de una vez.
            let error = await Task.detached(priority: .userInitiated) { asAdmin(stuck) }.value
            for url in stuck where (try? FileManager.default.attributesOfItem(atPath: url.path)) == nil {
                forget(url, in: models)
            }
            if let error, firstError == nil { firstError = error }
        }
        return firstError
    }

    @MainActor
    private static func forget(_ url: URL, in models: [BrowserModel]) {
        let path = url.standardizedFileURL.path
        for model in models {
            model.items.removeAll { $0.url.standardizedFileURL.path == path }
            model.selection = model.selection.filter { $0.standardizedFileURL.path != path }
        }
    }

    /// Todo lo que hay dentro de `folder` (para «Vaciar Papelera»).
    static func contents(of folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0) }
    }
}
