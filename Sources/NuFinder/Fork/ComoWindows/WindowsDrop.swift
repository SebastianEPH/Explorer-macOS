import AppKit
import SwiftUI

/// Fork: arrastrar y soltar como en Windows 11.
/// - Soltar sobre un segmento de la ruta lo mueve (o copia) a esa carpeta.
/// - Soltar sobre una pestaña lo lleva a la carpeta de esa pestaña; si se mantiene encima, la pestaña se abre.
/// - Soltar sobre una app abre los archivos con ella (antes se movían dentro del paquete de la app).
/// `windows.dropTargets` apagado = original.
@MainActor
enum WindowsDrop {
    static let key = "windows.dropTargets"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    nonisolated static func isApplication(_ url: URL) -> Bool { url.pathExtension.lowercased() == "app" }

    /// Enganche de `moveDroppedItems`. `true` = ya se ocupó.
    static func openWithApp(_ urls: [URL], destination: URL, enabled: Bool = WindowsDrop.isOn,
                            opener: ([URL], URL) -> Void = { urls, app in
                                NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                            }) -> Bool {
        guard enabled, isApplication(destination), !urls.contains(destination) else { return false }
        opener(urls, destination)
        return true
    }

    /// Mover/copiar lo soltado a `destination` (misma regla que en la lista: ⌥/⇧ copian, otro disco copia).
    static func drop(_ urls: [URL], into destination: URL, browser: BrowserModel) {
        guard !HomePage.isHome(destination) else { return }
        let move = !DragCopy.isCopy(urls, to: destination)
        let target = destination.standardizedFileURL
        let sources = urls.filter {
            $0.standardizedFileURL != target && (!move || $0.standardizedFileURL.deletingLastPathComponent() != target)
        }
        guard !sources.isEmpty, let operations = KeyWindowFocus.shared.operations else { return }
        Task { await browser.transfer(sources: sources, destination: destination, move: move, operations: operations) }
    }
}

private struct WindowsDropTarget: ViewModifier {
    let url: URL
    let browser: BrowserModel
    var onHover: (() -> Void)?
    @State private var targeted = false
    @State private var springTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        if WindowsDrop.isOn {
            content
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(targeted ? 0.22 : 0)))
                .instantFileDrop(destination: url) { urls in
                    WindowsDrop.drop(urls, into: url, browser: browser)
                } isTargeted: { now in
                    targeted = now
                    springTask?.cancel()
                    guard now, let onHover else { return }
                    springTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(700))
                        if !Task.isCancelled { onHover() }
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    /// Fork: zona donde soltar archivos (segmentos de la ruta, pestañas).
    func windowsDropTarget(_ url: URL, browser: BrowserModel, onHover: (() -> Void)? = nil) -> some View {
        modifier(WindowsDropTarget(url: url, browser: browser, onHover: onHover))
    }
}
