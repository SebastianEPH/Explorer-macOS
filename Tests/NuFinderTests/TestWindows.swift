import AppKit
@testable import NuFinder

/// Las suites corren en paralelo y todas abren ventanas reales: «la primera ventana nueva» puede
/// ser la de otra prueba (que luego se navegaba o se cerraba y le borraba la memoria de pestañas).
/// Aquí se busca la ventana nueva que muestra la carpeta pedida.
@MainActor
enum TestWindows {
    static func window(at url: URL, excluding before: Set<ObjectIdentifier>, timeout: Double = 3) async throws -> NSWindow? {
        _ = NSApplication.shared
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        func isMine(_ window: NSWindow) -> Bool {
            guard !before.contains(ObjectIdentifier(window)),
                  let browser = KeyWindowFocus.shared.browser(for: window) else { return false }
            return browser.currentURL.standardizedFileURL.resolvingSymlinksInPath().path == target
        }
        for _ in 0..<Int(timeout * 10) {
            if let window = NSApp.windows.first(where: isMine) { return window }
            try await Task.sleep(for: .milliseconds(100))
        }
        // Si la ventana se fue a otra carpeta, como antes: la primera nueva.
        return NSApp.windows.first { !before.contains(ObjectIdentifier($0)) }
    }
}

/// Clics de verdad (eventos de ratón) en filas de la barra lateral.
/// SwiftUI recuerda dónde fue el último clic de prueba del proceso y después solo deja pulsar en esa
/// misma posición (en la app real no pasa: cada clic llega con su posición). Por eso cada clic va en
/// su propio proceso: `#expect(processExitsWith:)` con `SidebarClicker` dentro.
@MainActor
enum SidebarClicker {
    static func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    /// Discos que muestra la barra lateral, en su orden.
    static var volumes: [URL] {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
    }

    /// Ventana nueva en una carpeta temporal → clic en la fila `offset` de «Ubicaciones» (0 = primer disco)
    /// en `x` (negativo = desde el borde derecho de la celda) y `dy` desde el centro.
    static func click(locationsOffset offset: Int, x: CGFloat = 40, dy: CGFloat = 0) async throws -> (NSWindow, BrowserModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SidebarClick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        try await Task.sleep(for: .seconds(1))
        guard let window = try await TestWindows.window(at: root, excluding: before),
              let browser = KeyWindowFocus.shared.browser(for: window) else { throw CocoaError(.featureUnsupported) }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(800))
        // La barra lateral es la tabla más a la izquierda; «Ubicaciones» es su segunda cabecera.
        guard let sidebar = views(NSTableView.self, in: window.contentView!)
            .min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) else { throw CocoaError(.featureUnsupported) }
        let headers = (0..<sidebar.numberOfRows).filter { row in
            sidebar.rowView(atRow: row, makeIfNecessary: true)?.subviews
                .contains { String(describing: type(of: $0)).contains("Header") } == true
        }
        guard headers.count >= 2 else { throw CocoaError(.featureUnsupported) }
        let row = headers[1] + 1 + offset
        sidebar.scrollRowToVisible(row)
        try await Task.sleep(for: .milliseconds(200))
        let rect = sidebar.rect(ofRow: row)
        let cell = sidebar.view(atColumn: 0, row: row, makeIfNecessary: false)?.frame ?? rect
        let point = sidebar.convert(NSPoint(x: x >= 0 ? rect.minX + x : cell.maxX + x, y: rect.midY + dy), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!)
        }
        try await Task.sleep(for: .milliseconds(800))
        return (window, browser)
    }
}

/// Ajustes de usar y tirar para una prueba, guardados en la carpeta temporal. Con un nombre normal
/// (`UserDefaults(suiteName: "X.\(UUID())")`) cada prueba dejaba un archivo en ~/Library/Preferences.
enum TestDefaults {
    static func name(_ prefix: String) -> String {
        NSTemporaryDirectory() + "explorer-ajustes/\(prefix)-\(UUID().uuidString)"
    }
}
