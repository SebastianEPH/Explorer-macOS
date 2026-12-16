import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork: soltar archivos al instante, sean 1 o 50.
/// Con `.dropDestination(for: FileDragPayload.self)` SwiftUI cargaba cada elemento por separado
/// desde el portapapeles del arrastre; con 2 o más (que llegan como rutas `public.file-url`)
/// preparaba una copia de cada carpeta antes de llamar al cierre: al soltar no pasaba nada y,
/// minutos después, salía la ventana de mover con errores. Aquí se leen todas las rutas del
/// portapapeles del arrastre de una vez, como hace el Finder, y se mueven sin esperar.
enum InstantDrop {
    static let types: [UTType] = [.fileURL, .freeloaderFileSelection]

    /// Rutas que lleva el arrastre (todas, en orden).
    static func urls(from pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        if !urls.isEmpty { return urls }
        // Selección propia de Explorer (por si el portapapeles aún no tiene las rutas).
        for item in pasteboard.pasteboardItems ?? [] {
            if let data = item.data(forType: NSPasteboard.PasteboardType(UTType.freeloaderFileSelection.identifier)),
               let payload = try? JSONDecoder().decode(FileDragPayload.self, from: data) {
                return payload.urls
            }
        }
        return []
    }
}

private struct InstantDropDelegate: DropDelegate {
    let enabled: Bool
    var destination: URL? = nil // Fork: para saber si se copia (otro disco)
    let perform: ([URL]) -> Void
    let isTargeted: (Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool { enabled && info.hasItemsConforming(to: InstantDrop.types) }
    func dropEntered(info: DropInfo) { isTargeted(true) }
    func dropExited(info: DropInfo) { isTargeted(false) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        enabled ? DropProposal(operation: DragCopy.isCopy(InstantDrop.urls(), to: destination) ? .copy : .move) : DropProposal(operation: .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted(false)
        guard enabled else { return false }
        let urls = InstantDrop.urls()
        if !urls.isEmpty { perform(urls); return true }
        // Último recurso: cargar las rutas desde los proveedores (sin copiar archivos).
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        var loaded = [URL?](repeating: nil, count: providers.count)
        let group = DispatchGroup()
        for (index, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data { loaded[index] = URL(dataRepresentation: data, relativeTo: nil) }
                group.leave()
            }
        }
        group.notify(queue: .main) { perform(loaded.compactMap { $0 }) }
        return true
    }
}

extension View {
    /// Fork: sustituye a `.dropDestination(for: FileDragPayload.self)`; entrega todas las rutas al soltar.
    func instantFileDrop(enabled: Bool = true, destination: URL? = nil, perform: @escaping ([URL]) -> Void, isTargeted: @escaping (Bool) -> Void = { _ in }) -> some View {
        onDrop(of: InstantDrop.types, delegate: InstantDropDelegate(enabled: enabled, destination: destination, perform: perform, isTargeted: isTargeted))
    }
}
