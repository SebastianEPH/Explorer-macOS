import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Arrastrar entrega la ruta original y la lista marca una sola selección (toda la fila).
@Suite(.serialized) @MainActor
struct DragAndSelectionTests {
    private func spin(_ seconds: Double = 0.3) async throws {
        _ = NSApplication.shared
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    // Unitaria: lo que lee la otra app del portapapeles del arrastre es la ruta original.
    @Test func dragPasteboardHoldsOriginalPaths() async throws {
        let board = NSPasteboard(name: .init("explorer.test.drag.\(UUID().uuidString)"))
        board.clearContents()
        board.setString("/Users/x/Library/Caches/com.apple.SwiftUI.Drag-1/copia", forType: .string) // lo que dejaba SwiftUI
        let folder = URL(fileURLWithPath: "/Volumes/NVMe 2TB/PDF RAV 4 2013", isDirectory: true)
        let file = URL(fileURLWithPath: "/Volumes/NVMe 2TB/asd.txt")
        FileDragPayload.replaceDragPasteboard(with: [folder, file], pasteboard: board)
        try await spin(0.2)
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        #expect(urls.map(\.path) == [folder.path, file.path])
        #expect(board.string(forType: .string)?.contains("Caches") != true)
        board.releaseGlobally()
    }

    // Unitaria: qué filas se marcan.
    @Test func rowsFollowTheSelection() {
        let items = ["a", "b", "c"].map { FileItem(url: URL(fileURLWithPath: "/tmp/\($0)"), name: $0, isDirectory: false, isSymbolicLink: false, size: 0, modified: nil, created: nil, kind: "") }
        #expect(TableSelectionSync.rows(for: [items[2].url, items[0].url], in: items) == IndexSet([0, 2]))
        #expect(TableSelectionSync.rows(for: [], in: items).isEmpty)
    }

    // Completa + flujo: ventana real en lista → la selección cambia sin pasar por la tabla
    // (como el clic sobre el nombre) → la tabla marca esa fila entera, no solo el nombre en azul claro.
    @Test func listMarksTheWholeRowWhenSelectionChangesOutsideTheTable() async throws {
        UserDefaults.standard.set(true, forKey: TableSelectionSync.key)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Sel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] { try Data().write(to: root.appendingPathComponent(name)) }
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        try await spin(0.8)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<40 where browser.displayedItems.isEmpty { try await spin(0.1) }
        browser.viewMode = .list
        try await spin(1)
        var found: NSTableView?
        for _ in 0..<30 where found == nil {
            if let content = window.contentView { found = TableSelectionSync.table(near: content) }
            if found == nil { try await spin(0.1) }
        }
        let table = try #require(found, "la lista tiene su tabla")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil) // el clic sobre el nombre no le da el foco a la tabla
        browser.selection = [browser.displayedItems[1].url]
        try await spin(0.5)
        #expect(table.selectedRowIndexes == IndexSet([1]))
        #expect(window.firstResponder === table, "la tabla tiene el foco: la fila se ve en azul fuerte, no apagada")
    }
}
