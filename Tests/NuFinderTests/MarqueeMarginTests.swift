import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Arrastrar desde el margen a la izquierda del icono: lo cogía la tabla de macOS, que seleccionaba
/// fila a fila cambiando el modelo (≈100 ms por fila).
@Suite(.serialized) @MainActor
struct MarqueeMarginTests {
    @Test(arguments: [false, true]) func draggingFromTheLeftMarginIsTheBox(split: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Margin-\(UUID().uuidString)", isDirectory: true)
        for i in 0..<30 { try FileManager.default.createDirectory(at: root.appendingPathComponent("carpeta \(i)"), withIntermediateDirectories: true) }
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        window.setContentSize(NSSize(width: 1300, height: 700))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        browser.viewMode = .list
        WindowSplitPanes.shared.set(split, for: browser)
        defer { WindowSplitPanes.shared.set(false, for: browser) }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(2))
        let installer = try #require(SidebarClicker.views(TableMarqueeInstaller.InstallerView.self, in: window.contentView!).first)
        let table = try #require(TableSelectionSync.table(near: installer))
        func event(_ type: NSEvent.EventType, x: CGFloat, row: Int) -> NSEvent {
            let p = table.convert(NSPoint(x: x, y: table.rect(ofRow: row).midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let column = table.rect(ofColumn: 0).minX
        // Toda la franja antes del icono, incluido el margen que no es de ninguna columna.
        for x in [column - 4, column + 2, column + 8] where x >= table.visibleRect.minX {
            browser.selection = []
            #expect(installer.handle(event(.leftMouseDown, x: x, row: 1)) == nil, "x=\(x - column): lo cogió la tabla")
            for row in 2..<8 { _ = installer.handle(event(.leftMouseDragged, x: x + CGFloat(row) * 20, row: row)) }
            #expect(browser.selection.isEmpty, "la selección del modelo no cambia mientras se arrastra")
            _ = installer.handle(event(.leftMouseUp, x: x + 140, row: 7))
            #expect(browser.selection.count == 7)
            try await Task.sleep(for: .milliseconds(600))
        }
        // Sobre el icono y el nombre se sigue arrastrando el archivo.
        #expect(installer.handle(event(.leftMouseDown, x: column + 24, row: 1)) != nil)
        _ = installer.handle(event(.leftMouseUp, x: column + 24, row: 1))
    }
}
