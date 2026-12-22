import AppKit
import Testing
@testable import NuFinder

@MainActor
struct TabDetachTests {
    @Test func onlyFarEnoughAndNotLastOrPinned() {
        #expect(TabDetach.shouldDetach(translation: CGSize(width: 0, height: 60), tabCount: 2, isPinned: false))
        #expect(TabDetach.shouldDetach(translation: CGSize(width: 0, height: -60), tabCount: 2, isPinned: false))
        #expect(!TabDetach.shouldDetach(translation: CGSize(width: 200, height: 10), tabCount: 2, isPinned: false))
        #expect(!TabDetach.shouldDetach(translation: CGSize(width: 0, height: 60), tabCount: 1, isPinned: false))
        #expect(!TabDetach.shouldDetach(translation: CGSize(width: 0, height: 60), tabCount: 3, isPinned: true))
    }

    @Test func offByDefault() {
        #expect(UserDefaults(suiteName: "TabDetachDefaults-\(UUID())")!.bool(forKey: TabDetach.enabledKey) == false)
        #expect(DefaultSettings.mine[TabDetach.enabledKey] as? Bool == true)
    }

    /// Flujo: ventana con dos pestañas → se separa la segunda → ventana nueva en su carpeta, la original se queda con una.
    @Test func detachingOpensRealWindowAndRemovesTab() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Detach-\(UUID().uuidString)", isDirectory: true)
        let other = root.appendingPathComponent("Otra", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        guard let window = try await TestWindows.window(at: root, excluding: before),
              let browser = KeyWindowFocus.shared.browser(for: window) else { Issue.record("sin ventana"); return }
        browser.newTab(at: other)
        #expect(browser.tabs.count == 2)
        let tabID = try #require(browser.tabs.last?.id)
        let before2 = Set(NSApp.windows.map(ObjectIdentifier.init))
        #expect(TabDetach.detach(tabID, from: browser, at: NSPoint(x: 400, y: 400)))
        #expect(browser.tabs.count == 1)
        let detached = try await TestWindows.window(at: other, excluding: before2)
        let model = detached.flatMap { KeyWindowFocus.shared.browser(for: $0) }
        #expect(model?.currentURL.lastPathComponent == "Otra")
        // La última pestaña no se separa
        #expect(!TabDetach.detach(browser.tabs[0].id, from: browser, at: nil))
        detached?.close(); window.close()
    }
}

struct TrailingPathTests {
    /// La ruta se ve desde la derecha: la carpeta actual entera, lo primero es lo que se corta.
    @Test func lastFolderAlwaysFits() {
        #expect(TrailingPathLayout.visibleCount(widths: [100, 10, 120, 10, 150], spacing: 3, in: 170) == 2)
        #expect(TrailingPathLayout.visibleCount(widths: [100, 10, 150], spacing: 3, in: 1000) == 3)
    }
}
