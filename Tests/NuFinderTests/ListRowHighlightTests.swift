import AppKit
import Testing
@testable import NuFinder

@MainActor
struct ListRowHighlightTests {
    @Test func selectedRowIsDrawnWithoutTheSystemBlue() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window([:], files: ["Fotos/", "Roms/", "a.txt", "b.txt"])
                browser.viewMode = .list
                try await Task.sleep(for: .seconds(1.5))
                browser.selection = Set(browser.items.filter { $0.name == "Roms" }.map(\.url))
                try await Task.sleep(for: .seconds(1.5))
                guard let table = SidebarClicker.views(NSTableView.self, in: window.contentView!)
                    .first(where: { $0.tableColumns.count >= 3 }) else { exit(3) }
                guard table.selectionHighlightStyle == .none,
                      table.subviews.contains(where: { $0 is RowHighlightView }) else { exit(1) }
                // El gris va detrás de las celdas: encima oscurecía el icono y el nombre.
                var behind = 0
                table.enumerateAvailableRowViews { rowView, _ in
                    if let fill = rowView.subviews.first as? RowFill, !fill.isHidden { behind += 1 }
                }
                guard behind == 1 else { exit(2) }
                if let path = ProcessInfo.processInfo.environment["EXPLORER_CAPTURE"] {
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", path]
                    try capture.run(); capture.waitUntilExit()
                }
                browser.viewMode = .icons
                try await Task.sleep(for: .seconds(1.5))
                if let path = ProcessInfo.processInfo.environment["EXPLORER_CAPTURE"] {
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", path + ".icons.png"]
                    try capture.run(); capture.waitUntilExit()
                }
                exit(0)
            }.value
        }
    }

    // Apagar lo seleccionado se quitó: se confundía con «Cortar».
    @Test func dimmingSelectionWasRemoved() {
        let defaults = UserDefaults(suiteName: TestDefaults.name("Dim"))!
        defaults.set(true, forKey: "list.dimSelected")
        RemovedFeatures.cleanDefaults(defaults)
        #expect(defaults.object(forKey: "list.dimSelected") == nil)
        #expect(DefaultSettings.mine["list.dimSelected"] == nil)
    }
}
