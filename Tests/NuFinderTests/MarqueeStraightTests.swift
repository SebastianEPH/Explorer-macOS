import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Arrastrar recto hacia abajo (recuadro sin ancho) tiene que coger todas las filas por las que pasa,
/// y cada una tiene que verse marcada.
@Suite(.serialized) @MainActor
struct MarqueeStraightTests {
    @Test(arguments: [CGFloat(0), 0.5, 30, -6]) func everyRowCrossedIsSelectedAndPainted(sideways: CGFloat) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Recto-\(UUID().uuidString)", isDirectory: true)
        for i in 10..<50 { try FileManager.default.createDirectory(at: root.appendingPathComponent("carpeta \(i)"), withIntermediateDirectories: true) }
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        window.setContentSize(NSSize(width: 1300, height: 600))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        browser.viewMode = .list
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(2))
        let installer = try #require(SidebarClicker.views(TableMarqueeInstaller.InstallerView.self, in: window.contentView!).first)
        let table = try #require(TableSelectionSync.table(near: installer))
        let x = table.rect(ofColumn: 0).minX + 3
        func send(_ type: NSEvent.EventType, _ px: CGFloat, _ py: CGFloat) {
            _ = installer.handle(NSEvent.mouseEvent(with: type, location: table.convert(NSPoint(x: px, y: py), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        send(.leftMouseDown, x, table.rect(ofRow: 1).midY)
        var problems: [String] = []
        for row in 2..<10 {
            send(.leftMouseDragged, x + sideways, table.rect(ofRow: row).midY)
            try await Task.sleep(for: .milliseconds(30))
            let painter = try #require(table.subviews.compactMap { $0 as? RowHighlightView }.first)
            if painter.previewRows != Set(1...row) { problems.append("fila \(row): coge \(painter.previewRows?.sorted() ?? [])") }
            table.enumerateAvailableRowViews { view, index in
                let marked = view.subviews.compactMap { $0 as? RowFill }.first.map { !$0.isHidden && $0.outlined } ?? false
                if marked != (1...row).contains(index) { problems.append("paso \(row): fila \(index) pintada=\(marked)") }
            }
        }
        send(.leftMouseUp, x + sideways, table.rect(ofRow: 9).midY)
        try await Task.sleep(for: .milliseconds(500))
        #expect(problems.isEmpty, "\(problems.prefix(4))")
        #expect(browser.selection.count == 9)
    }
}
