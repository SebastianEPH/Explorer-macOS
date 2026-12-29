import AppKit
import Foundation
import Testing
@testable import NuFinder

@Suite(.serialized) @MainActor
struct CleanWindowTests {
    private func model() -> BrowserModel {
        BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false)
    }

    @Test func offCopiesTheLastWindowAndOnStartsClean() {
        let defaults = UserDefaults(suiteName: TestDefaults.name("Clean"))!
        defaults.set(false, forKey: WindowSplitPanes.cleanKey)
        let panes = WindowSplitPanes(defaults: defaults)
        let first = model()
        panes.set(true, for: first)
        #expect(panes.isOn(model()))
        defaults.set(true, forKey: WindowSplitPanes.cleanKey)
        #expect(!panes.isOn(model()))
        #expect(panes.isOn(first), "la ventana que ya lo tenía no cambia")
    }

    // Flujo: panel dividido en una ventana → abrir otra → sale con un solo panel.
    @Test func newWindowOpensWithOnePanel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Clean-\(UUID().uuidString)", isDirectory: true)
        let second = root.appendingPathComponent("otra", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        _ = NSApplication.shared
        UserDefaults.standard.set(true, forKey: WindowSplitPanes.cleanKey)
        var before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let one = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { one.close() }
        let first = try #require(KeyWindowFocus.shared.browser(for: one))
        WindowSplitPanes.shared.set(true, for: first)
        defer { WindowSplitPanes.shared.set(false, for: first) }
        before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: second)
        let two = try #require(try await TestWindows.window(at: second, excluding: before))
        defer { two.close() }
        #expect(!WindowSplitPanes.shared.isOn(try #require(KeyWindowFocus.shared.browser(for: two))))
        #expect(WindowSplitPanes.shared.isOn(first))
    }
}
