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
}
