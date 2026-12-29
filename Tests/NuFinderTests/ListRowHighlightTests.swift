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

    @Test func onlyWhatIsSelectedIsDimmed() {
        #expect(SelectionDim.amount(selected: true, on: true, strength: 0.3) == 0.3)
        #expect(SelectionDim.amount(selected: false, on: true, strength: 0.3) == 0)
        #expect(SelectionDim.amount(selected: true, on: false, strength: 0.3) == 0)
    }
}
