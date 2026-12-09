import AppKit
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct FileDragPayload: Codable, Transferable {
    let urls: [URL]

    init(urls: [URL]) {
        self.urls = urls
    }

    init(url: URL) {
        urls = [url]
    }

    var primaryURL: URL {
        urls[0]
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .freeloaderFileSelection)
        // Fork: se manda la ruta original (`public.file-url`), como el Finder. Con
        // `ProxyRepresentation(exporting: \.primaryURL)` SwiftUI copiaba el archivo a
        // ~/Library/Caches/com.apple.SwiftUI.Drag-… y la otra app recibía esa copia.
        DataRepresentation(contentType: .fileURL) { payload in
            payload.primaryURL.dataRepresentation
        } importing: { data in
            guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            return FileDragPayload(url: url)
        }
    }
}

extension UTType {
    static let freeloaderFileSelection = UTType(
        exportedAs: "net.miguelrodriguez.freeloader.file-selection"
    )
}

extension FileDragPayload {
    /// Fork: lo que se arrastra a otras apps. Con `.draggable` SwiftUI copiaba el archivo o la
    /// carpeta a ~/Library/Caches/com.apple.SwiftUI.Drag-… y la otra app recibía esa copia.
    /// Aquí solo se entregan datos (la ruta original y la selección), sin archivos que copiar.
    func itemProvider() -> NSItemProvider {
        Self.replaceDragPasteboard(with: urls)
        let provider = NSItemProvider()
        let url = primaryURL
        provider.suggestedName = url.lastPathComponent
        provider.registerDataRepresentation(forTypeIdentifier: UTType.freeloaderFileSelection.identifier, visibility: .ownProcess) { done in
            done(try? JSONEncoder().encode(self), nil); return nil
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { done in
            done(url.dataRepresentation, nil); return nil
        }
        return provider
    }

    /// Fork: SwiftUI, aunque solo reciba datos, escribe en el portapapeles del arrastre una promesa
    /// de archivo y, al soltar, copia el archivo o la carpeta a ~/Library/Caches/com.apple.SwiftUI.Drag-….
    /// En cuanto empieza el arrastre se cambia ese contenido por las rutas originales (como el Finder):
    /// la otra app recibe `/Volumes/…/carpeta` y nadie pide la copia.
    static func replaceDragPasteboard(with urls: [URL], pasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        let write = {
            pasteboard.clearContents()
            pasteboard.writeObjects(urls.map { $0 as NSURL })
        }
        DispatchQueue.main.async(execute: write)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: write)
    }
}
