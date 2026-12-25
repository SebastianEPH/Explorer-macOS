import AppKit
import Testing
@testable import NuFinder

/// Panel dividido con ventanas reales: los avisos y diálogos del panel derecho se ven (antes no salía nada).
@Suite(.serialized) @MainActor
struct SplitPaneTests {
    private func open() async throws -> (NSWindow, BrowserModel, BrowserModel, URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Dos-\(UUID().uuidString)", isDirectory: true)
        let right = root.appendingPathComponent("derecha", isDirectory: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: right.appendingPathComponent("a.txt"))
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        window.makeKeyAndOrderFront(nil)
        SplitOpenRequest.shared.open(right, from: browser) // abre el panel derecho en esa carpeta
        for _ in 0..<40 where PaneDialogs.secondary(of: browser)?.items.isEmpty != false { try await Task.sleep(for: .milliseconds(50)) }
        return (window, browser, try #require(PaneDialogs.secondary(of: browser)), right)
    }

    private func sheet(_ window: NSWindow) async throws -> NSWindow? {
        for _ in 0..<40 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(50)) }
        return window.attachedSheet
    }
    private func closed(_ window: NSWindow) async throws {
        for _ in 0..<40 where window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func dialogsOfTheRightPaneAppear() async throws {
        let (window, left, right, _) = try await open()
        defer { window.close() }
        #expect(WindowSplitPanes.shared.isOn(left) && right.items.map(\.name) == ["a.txt"])
        let steps: [(String, () -> Void, () -> Void)] = [
            ("error", { right.errorMessage = "algo falló" }, { right.errorMessage = nil }),
            ("nueva carpeta", { right.showsNewFolderPrompt = true }, { right.showsNewFolderPrompt = false }),
            ("etiquetas", { right.showsTagPrompt = true }, { right.showsTagPrompt = false }),
            ("información", { right.itemForInfo = right.items.first }, { right.itemForInfo = nil }),
            ("renombrar varios", { right.showsBatchRenamePrompt = true }, { right.showsBatchRenamePrompt = false }),
            ("detalle", { right.detailTitle = "Sumas"; right.detailText = "x" }, { right.detailTitle = nil }),
        ]
        for (name, show, hide) in steps {
            show()
            #expect(try await sheet(window) != nil, "no apareció: \(name)")
            hide()
            try await closed(window)
        }
    }

    // Flujo: en el panel derecho, crear una carpeta con un nombre que ya existe avisa.
    @Test func anErrorInTheRightPaneIsShown() async throws {
        let (window, left, right, _) = try await open()
        defer { window.close() }
        right.createFolder(named: "a.txt")
        #expect(try await sheet(window) != nil)
        #expect(left.errorMessage == nil)
        right.errorMessage = nil
        try await closed(window)
    }
}
