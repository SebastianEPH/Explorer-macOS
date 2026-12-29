import AppKit
import SwiftUI

@MainActor
enum WindowService {
    private static let closedWindowsKey = "recentlyClosedWindowPaths"

    static func open(at url: URL, topLeft: NSPoint? = nil) {
        DefaultSettings.useMineInTests() // Fork: las pruebas, con mi configuración
        let browser = BrowserModel(initialURL: url, restoresSession: false)
        let operations = FileOperationManager()
        let paneFocus = PaneFocusCoordinator()
        let root = ContentView()
            .environmentObject(browser)
            .environmentObject(operations)
            .environmentObject(paneFocus)
            .frame(minWidth: 820, minHeight: 480)
            .background(KeyWindowReader(focus: paneFocus, browser: browser, operations: operations))
        let controller = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: controller)
        let splitPane = UserDefaults.standard.bool(forKey: WindowSplitPanes.lastUsedKey)
        window.setContentSize(NSSize(width: splitPane ? 1180 : 1040, height: 680))
        window.title = "Explorer"
        window.representedURL = url
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] // Fork: barra lateral bajo la barra de arriba (si no, sale en blanco)
        // Ventana nueva siempre aislada, aunque macOS tenga «Preferir pestañas: siempre».
        window.tabbingMode = .disallowed
        WindowLifetime.keep(window) // Fork: la ventana vive hasta cerrarse y se libera una sola vez
        window.center()
        if let topLeft { window.setFrameTopLeftPoint(NSPoint(x: topLeft.x - 120, y: topLeft.y + 20)) } // Fork: pestaña separada, donde se soltó
        window.makeKeyAndOrderFront(nil)
    }

    static var canReopenClosedWindow: Bool {
        !closedWindowPaths.isEmpty
    }

    static func recordClosedWindow(at url: URL) {
        var paths = closedWindowPaths
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(10)), forKey: closedWindowsKey)
    }

    static func reopenLastClosedWindow() {
        var paths = closedWindowPaths
        guard !paths.isEmpty else { return }
        let path = paths.removeFirst()
        UserDefaults.standard.set(paths, forKey: closedWindowsKey)
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard HomePage.isHome(url) || FileManager.default.fileExists(atPath: url.path) else {
            reopenLastClosedWindow()
            return
        }
        open(at: url)
    }

    private static var closedWindowPaths: [String] {
        UserDefaults.standard.stringArray(forKey: closedWindowsKey) ?? []
    }
}
