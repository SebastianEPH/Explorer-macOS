import AppKit
import SwiftUI

/// Fork: como en Windows, el portapapeles de archivos es el del sistema: ⌘C en Explorer se pega
/// en el Finder, Mail o WhatsApp, y archivos copiados en otra app se pegan en Explorer.
/// `windows.systemClipboard` apagado = original (portapapeles solo de Explorer).
@MainActor
enum WindowsClipboard {
    static let key = "windows.systemClipboard"
    static let cutType = NSPasteboard.PasteboardType("com.explorer.cut")
    nonisolated(unsafe) static var pasteboard = NSPasteboard.general
    private static var ownChangeCount = -1
    private static var cachedCount = -1
    private static var cachedURLs: [URL] = []

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Explorer copió o cortó: también al portapapeles del sistema.
    static func publish(_ urls: [URL], cut: Bool) {
        guard isOn else { return }
        if urls.isEmpty {
            // Tras pegar lo cortado se vacía, como Windows; solo si sigue siendo lo nuestro.
            if pasteboard.changeCount == ownChangeCount { pasteboard.clearContents(); ownChangeCount = pasteboard.changeCount }
            return
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        if cut { pasteboard.setData(Data(), forType: cutType) }
        ownChangeCount = pasteboard.changeCount
    }

    /// Archivos que otra app puso en el portapapeles después de lo último de Explorer (nil = ninguno).
    static func external() -> [URL]? {
        guard isOn else { return nil }
        let count = pasteboard.changeCount
        guard count != ownChangeCount else { return nil }
        if count != cachedCount {
            cachedCount = count
            cachedURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
        return cachedURLs.isEmpty ? nil : cachedURLs
    }
}
