import AppKit
import Testing
@testable import NuFinder

/// Lista: el nombre se queda con todo el espacio y las demás columnas van pegadas a la derecha.
@MainActor
struct ColumnFillTests {
    @Test func otherColumnsStayAtTheRightWhileResizing() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window(
                    ["list.columnsToRight": true, "files.kindColumn": "extension", "files.narrowSizeColumn": true], files: ["DevOps/", "a.txt"])
                browser.viewMode = .list
                for width in [1200.0, 1500.0, 1100.0] {
                    window.setContentSize(NSSize(width: width, height: 600))
                    try await Task.sleep(for: .milliseconds(900))
                    guard let table = SidebarClicker.views(NSTableView.self, in: window.contentView!)
                        .first(where: { $0.tableColumns.count >= 4 }), let clip = table.enclosingScrollView?.contentView else { exit(3) }
                    let visible = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
                    let free = visible - table.rect(ofColumn: table.tableColumns.count - 1).maxX
                    let others = table.tableColumns.dropFirst().reduce(0) { $0 + $1.width }
                    try? "\(width): free \(free) name \(table.tableColumns[0].width) others \(others) clip \(clip.bounds.width) cols \(table.tableColumns.map(\.width))\n"
                        .write(toFile: NSTemporaryDirectory() + "columns-\(Int(width)).txt", atomically: true, encoding: .utf8)
                    guard abs(free) < 24, others < 420 else { exit(1) }
                }
                exit(0)
            }.value
        }
    }

    // Arrastrar desde el hueco a la derecha del nombre abre el recuadro y selecciona las filas.
    @Test func draggingBesideTheNameSelectsRows() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window([:], files: ["a.txt", "b.txt", "c.txt"])
                browser.viewMode = .list
                try await Task.sleep(for: .seconds(1.5))
                browser.selection = []
                guard let table = SidebarClicker.views(NSTableView.self, in: window.contentView!)
                    .first(where: { $0.tableColumns.count >= 3 }) else { exit(3) }
                let x = table.rect(ofColumn: 0).minX + 300
                func send(_ type: NSEvent.EventType, row: Int) {
                    let point = table.convert(NSPoint(x: x + CGFloat(row), y: table.rect(ofRow: row).midY), to: nil)
                    NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
                send(.leftMouseDown, row: 0)
                send(.leftMouseDragged, row: 2)
                send(.leftMouseUp, row: 2)
                try await Task.sleep(for: .milliseconds(400))
                exit(browser.selection.count == 3 ? 0 : 1)
            }.value
        }
    }

    @Test func onlyIconAndNameAreNotBlank() {
        #expect(!TableMarquee.isBlankBesideName(x: 45, name: "a.txt", compact: true))
        #expect(TableMarquee.isBlankBesideName(x: 300, name: "a.txt", compact: true))
        #expect(!TableMarquee.isBlankBesideName(x: 300, name: "a.txt", compact: false))
    }
}
