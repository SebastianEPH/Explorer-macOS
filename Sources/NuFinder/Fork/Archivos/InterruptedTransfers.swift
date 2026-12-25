import Foundation

/// Fork: qué hacer al abrir Explorer si se cerró a mitad de una copia o un movimiento.
/// El original borraba el destino cuando existían los dos lados. Pero lo que se copia llega primero a un
/// nombre oculto (`.nufinder-partial-…`) y solo toma su nombre al terminar: el destino está entero o ya
/// estaba antes, y borrarlo perdía archivos. Y lo que quedaba a medias al mover (cuyo original ya no
/// está) se quedaba oculto para siempre.
enum InterruptedTransfers {
    static let prefix = ".nufinder-partial-"

    /// Solo la app instalada usa el diario real: antes las pruebas lo compartían y, al arrancar,
    /// «recuperaban» (borrando destinos) lo que la app estaba copiando en ese momento.
    static func journalFile(_ original: URL) -> URL {
        DefaultSettings.isInstalledApp ? original : FileManager.default.temporaryDirectory
            .appendingPathComponent("explorer-journal-\(ProcessInfo.processInfo.processIdentifier).json")
    }

    /// Lo que quedó a medias al mover vuelve a verse, con su nombre; lo de una copia se quita (el original
    /// sigue entero). Nada más se toca.
    static func recover(_ entries: [JournalEntry]) {
        for (folder, group) in Dictionary(grouping: entries, by: { URL(fileURLWithPath: $0.targetPath).deletingLastPathComponent() }) {
            let started = (group.map(\.createdAt).min() ?? .distantPast).addingTimeInterval(-2)
            let partials = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [])
                .filter { $0.lastPathComponent.hasPrefix(prefix) }
                .filter { ((try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) >= started }
            let moves = group.filter(\.isMove)
            for partial in partials {
                if let move = moves.first { rescue(partial, as: URL(fileURLWithPath: move.targetPath)) }
                else { try? FileManager.default.removeItem(at: partial) }
            }
        }
    }

    /// Pone a la vista lo que se había traído hasta el momento. true = quedó con un nombre visible.
    @discardableResult
    static func rescue(_ partial: URL, as target: URL) -> Bool {
        if (try? FileManager.default.moveItem(at: partial, to: target)) != nil { return true }
        let free = FileOperationManager.uniqueDestination(for: target, in: target.deletingLastPathComponent())
        return (try? FileManager.default.moveItem(at: partial, to: free)) != nil
    }
}
