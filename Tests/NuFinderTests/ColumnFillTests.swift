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
                    let free = clip.bounds.width - table.rect(ofColumn: table.tableColumns.count - 1).maxX
                    let others = table.tableColumns.dropFirst().reduce(0) { $0 + $1.width }
                    try? "\(width): free \(free) name \(table.tableColumns[0].width) others \(others) clip \(clip.bounds.width) cols \(table.tableColumns.map(\.width))\n"
                        .write(toFile: NSTemporaryDirectory() + "columns-\(Int(width)).txt", atomically: true, encoding: .utf8)
                    guard abs(free) < 24, others < 420 else { exit(1) }
                }
                exit(0)
            }.value
        }
    }
}
