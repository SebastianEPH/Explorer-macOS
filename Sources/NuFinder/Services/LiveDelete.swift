import AppKit

/// Fork: borrar en la Papelera (para siempre o «Vaciar») bloqueaba la ventana y la lista no cambiaba
/// hasta el final. Ahora se borra en segundo plano y cada elemento desaparece de la lista en cuanto
/// se borra, como en Windows. Es un arreglo: sin ajuste.
enum LiveDelete {
    /// Borrado de un elemento; se sustituye en pruebas.
    nonisolated(unsafe) static var remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    /// Borra `urls` uno a uno; quita cada uno de las ventanas que lo muestran. Devuelve el primer error.
    @MainActor
    static func run(_ urls: [URL], models: [BrowserModel]) async -> String? {
        var firstError: String?
        for url in urls {
            let error: String? = await Task.detached(priority: .userInitiated) {
                do { try remove(url); return nil } catch { return error.localizedDescription }
            }.value
            if let error {
                if firstError == nil { firstError = error }
                continue
            }
            let path = url.standardizedFileURL.path
            for model in models {
                model.items.removeAll { $0.url.standardizedFileURL.path == path }
                model.selection = model.selection.filter { $0.standardizedFileURL.path != path }
            }
        }
        return firstError
    }

    /// Todo lo que hay dentro de `folder` (para «Vaciar Papelera»).
    static func contents(of folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0) }
    }
}
