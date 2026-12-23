import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Pestañas cuya carpeta ya no existe. Cada modelo usa sus propios ajustes (`defaults`).
@Suite(.serialized) @MainActor
struct MissingFolderTests {
    private func folder(_ name: String, file: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Missing-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent(file))
        return url.standardizedFileURL
    }

    private func settings(_ style: String) -> UserDefaults {
        let d = UserDefaults(suiteName: "Missing.\(UUID().uuidString)")!
        d.set(style, forKey: MissingFolders.key)
        return d
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<60 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }

    /// Como la app al abrirse: dos pestañas guardadas, y la carpeta de la segunda ya no existe.
    private func restored(_ style: String, active: Int = 0) async throws -> (BrowserModel, live: URL, gone: URL, UserDefaults) {
        let live = try folder("viva", file: "a.txt"), gone = try folder("borrada", file: "b.txt")
        try FileManager.default.removeItem(at: gone)
        let d = settings(style)
        d.set([live.path, gone.path], forKey: "openTabPaths")
        d.set(active, forKey: "activeTabIndex")
        let browser = BrowserModel(restoresSession: true, defaults: d)
        if active == 0 { try await wait { browser.items.count == 1 } }
        return (browser, live, gone, d)
    }

    // El fallo: al pulsar la pestaña de la carpeta borrada se veían los archivos de la otra (también en el modo original).
    @Test(arguments: ["", "message"]) func filesOfTheOtherTabAreNotShown(style: String) async throws {
        let (browser, _, gone, _) = try await restored(style)
        #expect(browser.items.map(\.name) == ["a.txt"])
        browser.selectTab(browser.tabs[1].id)
        try await wait { !browser.isLoading }
        #expect(browser.items.isEmpty)
        #expect(browser.missingFolders.contains(gone.path) == (style == "message"))
        #expect((browser.errorMessage == nil) == (style == "message"), "el mensaje va en la pestaña, sin aviso aparte")
    }

    // Flujo: la app abre con esa pestaña delante → mensaje; la carpeta vuelve → se abre sola.
    @Test func restoredActiveTabExplainsItAndRecovers() async throws {
        let (browser, _, gone, d) = try await restored("message", active: 1)
        try await wait { !browser.missingFolders.isEmpty }
        #expect(browser.currentURL.path == gone.path && browser.missingFolders == [gone.path] && browser.errorMessage == nil)
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: gone.appendingPathComponent("vuelve.txt"))
        await MissingFolders.refresh(browser, defaults: d)
        try await wait { browser.items.count == 1 }
        #expect(browser.items.map(\.name) == ["vuelve.txt"] && browser.missingFolders.isEmpty)
    }

    // «Cerrar la pestaña»: se cierra sola; la última nunca.
    @Test func closeStyleClosesItButNeverTheLastOne() async throws {
        let (browser, live, _, d) = try await restored("close")
        await MissingFolders.refresh(browser, defaults: d)
        #expect(browser.tabs.map(\.url.path) == [live.path])
        try FileManager.default.removeItem(at: live)
        try await wait { !browser.missingFolders.isEmpty }
        await MissingFolders.refresh(browser, defaults: d)
        #expect(browser.tabs.count == 1 && browser.missingFolders == [live.path])
    }

    // Atrás hacia una carpeta borrada: mensaje, y Adelante sigue funcionando.
    @Test func backToADeletedFolderThenForward() async throws {
        let first = try folder("primera", file: "1.txt"), second = try folder("segunda", file: "2.txt")
        let browser = BrowserModel(initialURL: first, restoresSession: false, defaults: settings("message"))
        try await wait { browser.items.count == 1 }
        browser.navigate(to: second)
        try await wait { browser.items.first?.name == "2.txt" }
        try FileManager.default.removeItem(at: first)
        browser.goBack()
        try await wait { !browser.missingFolders.isEmpty }
        #expect(browser.currentURL.path == first.path && browser.items.isEmpty)
        browser.goForward()
        try await wait { browser.items.count == 1 }
        #expect(browser.items.map(\.name) == ["2.txt"])
    }

    @Test func helpers() throws {
        #expect(MissingFolders.style(UserDefaults(suiteName: "Missing.\(UUID().uuidString)")!) == .original)
        #expect(DefaultSettings.mine[MissingFolders.key] as? String == "message")
        #expect(MissingFolders.missingDisk(URL(fileURLWithPath: "/Volumes/USB/fotos"), isMounted: { _ in false }) == "USB")
        #expect(MissingFolders.missingDisk(URL(fileURLWithPath: "/Volumes/USB/fotos"), isMounted: { _ in true }) == nil)
        #expect(MissingFolders.missingDisk(URL(fileURLWithPath: "/Users/x"), isMounted: { _ in false }) == nil)
        #expect(MissingFolders.nearestExisting(URL(fileURLWithPath: "/Users/no-existe-1/no-existe-2")).path == "/Users")
        #expect(!MissingFolders.isMissing(CocoaError(.fileReadNoPermission)))
    }
}
