import AppKit
import Testing
@testable import NuFinder

/// Doble clic en los huecos de una fila de la lista: abre, como en el Explorador de Windows.
/// Se llama al recuadro directamente: un doble clic simulado entero no se puede (`postEvent` cierra
/// el proceso de pruebas y lo da por bueno).
@MainActor
struct ListDoubleClickTests {
    @Test func doubleClickInTheBlankPartOfARowOpensIt() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window([:], files: ["vms/", "a.txt"])
                browser.viewMode = .list
                try await Task.sleep(for: .seconds(1.5))
                // Junto al nombre y en las columnas Tipo y Tamaño.
                for (column, x) in [(0, CGFloat(300)), (1, 10), (2, 20)] {
                    browser.navigate(to: browser.currentURL.lastPathComponent == "vms" ? browser.currentURL.deletingLastPathComponent() : browser.currentURL)
                    try await Task.sleep(for: .seconds(1))
                    browser.viewMode = .list // la carpeta puede recordar otra vista
                    try await Task.sleep(for: .seconds(1))
                    guard let table = SidebarClicker.views(NSTableView.self, in: window.contentView!)
                            .first(where: { $0.tableColumns.count >= 3 }),
                          let marquee = SidebarClicker.views(TableMarqueeInstaller.InstallerView.self, in: window.contentView!).first
                    else { exit(3) }
                    let point = table.convert(NSPoint(x: table.rect(ofColumn: column).minX + x, y: table.rect(ofRow: 0).midY), to: nil)
                    @MainActor func send(_ type: NSEvent.EventType, _ count: Int) {
                        _ = marquee.handle(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
                    }
                    send(.leftMouseDown, 1); send(.leftMouseUp, 1)
                    try await Task.sleep(for: .milliseconds(200))
                    if browser.currentURL.lastPathComponent == "vms" { exit(4) } // un clic no abre
                    send(.leftMouseDown, 2); send(.leftMouseUp, 2)
                    try await Task.sleep(for: .seconds(1))
                    if browser.currentURL.lastPathComponent != "vms" { exit(Int32(10 + column)) }
                }
                exit(0)
            }.value
        }
    }
}
