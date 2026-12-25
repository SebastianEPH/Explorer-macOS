import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Página «Este Mac»: favoritos y discos, en pestañas y ventanas nuevas.
@Suite(.serialized) @MainActor
struct HomePageTests {
    private func suite() -> UserDefaults { UserDefaults(suiteName: TestDefaults.name("Home"))! }

    private func folder(files: [String] = []) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files { try Data("x".utf8).write(to: url.appendingPathComponent(file)) }
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func waitForItems(_ count: Int, in browser: BrowserModel) async throws {
        for _ in 0..<50 where browser.items.count != count || browser.isLoading { try await Task.sleep(for: .milliseconds(100)) }
    }

    // MARK: unitarias

    @Test func defaultsKeepTheOriginalBehavior() {
        let d = suite()
        let here = URL(filePath: "/Applications", directoryHint: .isDirectory)
        #expect(BehaviorSettings.startURL(d) == nil)
        #expect(HomePage.newWindowURL(from: here, d) == here)
        #expect(!d.bool(forKey: HomePage.sidebarKey))
        for key in [BehaviorSettings.newTabFolderKey, HomePage.newWindowKey, BehaviorSettings.startFolderKey] {
            #expect(DefaultSettings.mine[key] as? String == HomePage.value)
        }
    }

    @Test func settingsValueOpensThePage() {
        let d = suite()
        d.set(HomePage.value, forKey: HomePage.newWindowKey)
        #expect(BehaviorSettings.folderURL(HomePage.value) == HomePage.url)
        #expect(HomePage.newWindowURL(from: URL(filePath: "/Applications"), d) == HomePage.url)
        #expect(HomePage.folderOnly(HomePage.url) == nil)
        #expect(HomePage.realFolder(HomePage.url) == FileManager.default.homeDirectoryForCurrentUser)
        #expect(BreadcrumbView.componentURLs(for: HomePage.url) == [HomePage.url])
    }

    // Lo guardado vacío pasa a la página; una carpeta elegida se respeta, y solo ocurre una vez.
    @Test func migrationRunsOnceAndRespectsChoices() {
        let d = suite()
        d.set("", forKey: BehaviorSettings.newTabFolderKey)
        d.set("downloads", forKey: BehaviorSettings.startFolderKey)
        HomePage.migrate(d)
        #expect(d.string(forKey: BehaviorSettings.newTabFolderKey) == HomePage.value)
        #expect(d.string(forKey: BehaviorSettings.startFolderKey) == "downloads")
        d.set("", forKey: BehaviorSettings.newTabFolderKey)
        HomePage.migrate(d)
        #expect(d.string(forKey: BehaviorSettings.newTabFolderKey) == "")
    }

    @Test func disksIncludeTheStartupDisk() throws {
        let disk = try #require(HomeVolume.mounted().first { $0.url.path == "/" })
        #expect(disk.usedFraction != nil)
        #expect(!disk.canEject)
    }

    // MARK: flujo

    // Carpeta → «+» abre la página → entrar en una carpeta → atrás → adelante: los archivos siguen ahí.
    @Test func newTabThenFolderThenBackAndForward() async throws {
        let root = try folder(files: ["a.txt", "b.txt"])
        let browser = BrowserModel(initialURL: root, restoresSession: false, defaults: suite())
        try await waitForItems(2, in: browser)
        let key = BehaviorSettings.newTabFolderKey, old = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(HomePage.value, forKey: key)
        browser.newTab()
        UserDefaults.standard.set(old, forKey: key)
        #expect(HomePage.isHome(browser.currentURL))
        #expect(browser.tabs.last?.title == HomePage.title)
        #expect(browser.items.isEmpty && !browser.isLoading && browser.errorMessage == nil)
        browser.goUp()
        #expect(HomePage.isHome(browser.currentURL))
        browser.navigate(to: root)
        try await waitForItems(2, in: browser)
        #expect(browser.items.count == 2)
        browser.goBack()
        #expect(HomePage.isHome(browser.currentURL) && browser.items.isEmpty)
        browser.goForward()
        try await waitForItems(2, in: browser)
        #expect(browser.items.count == 2)
        #expect(!browser.recentLocations.contains(where: HomePage.isHome))
    }

    // Crear ahí no hace nada y lo explica.
    @Test func cannotCreateInThePage() {
        let browser = BrowserModel(initialURL: HomePage.url, restoresSession: false, defaults: suite())
        #expect(browser.errorMessage == nil)
        browser.createFolder(named: "x")
        #expect(browser.errorMessage != nil)
    }

    // La pestaña se recuerda al cerrar y volver a abrir la app.
    @Test func sessionRestoresThePage() {
        let d = suite()
        let first = BrowserModel(defaults: d)
        first.navigate(to: HomePage.url)
        let second = BrowserModel(defaults: d)
        #expect(HomePage.isHome(second.currentURL))
        #expect(second.errorMessage == nil)
    }

    // MARK: completa

    // Ventana de verdad en la página: sin tabla de archivos; al entrar en una carpeta, sus archivos.
    @Test func windowShowsThePageAndThenAFolder() async throws {
        _ = NSApplication.shared
        let root = try folder(files: ["a.txt"])
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: HomePage.url)
        let window = try #require(try await TestWindows.window(at: HomePage.url, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        try await Task.sleep(for: .seconds(1))
        #expect(HomePage.isHome(browser.currentURL) && browser.errorMessage == nil)
        #expect(HomeVolumes.shared.volumes.contains { $0.url.path == "/" })
        #expect(SidebarClicker.views(NSTableView.self, in: window.contentView!).count == 1, "solo la barra lateral")
        browser.viewMode = .list
        browser.navigate(to: root)
        try await waitForItems(1, in: browser)
        try await Task.sleep(for: .milliseconds(500))
        #expect(SidebarClicker.views(NSTableView.self, in: window.contentView!).count == 2, "barra lateral y lista")
    }
}

/// «Este Mac» sin barra de ruta/búsqueda y sin carpetas frecuentes ni recientes en mi configuración.
struct HomePageCleanupTests {
    @Test func homeIsCleanInMine() {
        #expect(DefaultSettings.mine[PageTopBar.key] as? Bool == true)
        #expect(DefaultSettings.mine["home.showsFrequent"] as? Bool == false)
        #expect(DefaultSettings.mine["home.showsRecent"] as? Bool == false)
        let d = UserDefaults(suiteName: TestDefaults.name("ptb"))!
        #expect(PageTopBar.showsOnPages(d), "apagado = la barra se ve (original)")
    }
}
