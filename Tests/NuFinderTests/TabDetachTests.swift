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
        #expect(UserDefaults(suiteName: TestDefaults.name("TabDetachDefaults"))!.bool(forKey: TabDetach.enabledKey) == false)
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

struct ToolbarGapTests {
    /// Los menús «Ver/Ordenar/Filtrar» ocultos no reservan sitio (dejaban un hueco a la derecha).
    @Test func hiddenMenusDoNotReserveSpace() {
        let fixed = [true, true, true, true, true, false]
        #expect(CompactTabs.visibleButtons(fixed: fixed, windowsMenus: true, viewButton: false, filter: true, onPage: true) == 5)
        #expect(CompactTabs.visibleButtons(fixed: fixed, windowsMenus: true, viewButton: false, filter: true, onPage: false) == 7)
        #expect(CompactTabs.visibleButtons(fixed: fixed, windowsMenus: true, viewButton: true, filter: true, onPage: false) == 8)
        #expect(CompactTabs.visibleButtons(fixed: fixed, windowsMenus: false, viewButton: true, filter: true, onPage: false) == 5)
    }
}

struct PageToolbarTests {
    @Test func folderButtonsHiddenOnlyOnPages() {
        let d = UserDefaults(suiteName: TestDefaults.name("PT"))!
        #expect(!PageToolbar.hidesFolderButtons(at: HomePage.url, defaults: d), "sin tocar = original")
        d.set(true, forKey: PageToolbar.key)
        #expect(PageToolbar.hidesFolderButtons(at: HomePage.url, defaults: d))
        #expect(PageToolbar.hidesFolderButtons(at: NetworkPage.url, defaults: d))
        #expect(PageToolbar.hidesFolderButtons(at: AirDropPage.url, defaults: d))
        #expect(!PageToolbar.hidesFolderButtons(at: URL(filePath: "/Users"), defaults: d))
        #expect(DefaultSettings.mine[PageToolbar.key] as? Bool == true)
    }
}

@MainActor
struct UpFromDiskTests {
    @Test func diskRoots() {
        #expect(WindowsUp.isDiskRoot("/Volumes/NVMe 2TB"))
        #expect(WindowsUp.isDiskRoot("/"))
        #expect(!WindowsUp.isDiskRoot("/Volumes/NVMe 2TB/Juegos"))
        #expect(!WindowsUp.isDiskRoot("/Volumes"))
        #expect(DefaultSettings.mine[WindowsExplorer.upFromDiskKey] as? Bool == true)
    }

    /// Flujo: en la raíz del disco de arranque «/» (siempre existe) → ↑ → «Este Mac»; ‹ vuelve al disco.
    /// Apagado: «/» no tiene carpeta superior, se queda (original).
    @Test func upFromDiskOpensThisMacAndBackReturns() throws {
        UserDefaults.standard.set(true, forKey: WindowsExplorer.upFromDiskKey)
        let browser = BrowserModel(initialURL: URL(filePath: "/"), restoresSession: false)
        browser.goUp()
        #expect(browser.currentURL.path == HomePage.url.path)
        browser.goBack()
        #expect(browser.currentURL.path == "/")
        UserDefaults.standard.set(false, forKey: WindowsExplorer.upFromDiskKey)
        browser.goUp()
        #expect(browser.currentURL.path == "/")
    }
}
