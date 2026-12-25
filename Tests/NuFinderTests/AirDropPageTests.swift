import Foundation
import Testing
@testable import NuFinder

@MainActor
struct AirDropPageTests {
    @Test func pageIsNotAFolderAndHasItsOwnTitle() {
        #expect(HomePage.isHome(AirDropPage.url))
        #expect(HomePage.title(for: AirDropPage.url) == "AirDrop")
        #expect(HomePage.symbol(for: AirDropPage.url) == AirDropPage.symbol)
        #expect(HomePage.title(for: HomePage.url) == HomePage.title)
    }

    @Test func offByDefaultOnInMine() {
        let d = UserDefaults(suiteName: TestDefaults.name("airdrop"))!
        #expect(!AirDropPage.isOn(d))
        #expect(DefaultSettings.mine["sidebar.airDropInExplorer"] as? Bool == true)
    }

    @Test func dsclHexBecomesBytes() {
        #expect(AirDropPage.hexData("dsAttrTypeStandard:JPEGPhoto:\n ffd8 ff00") == Data([0xff, 0xd8, 0xff, 0x00]))
    }

    /// Flujo: navegar a la página la mantiene (no se convierte en «Este Mac») y se puede volver atrás.
    @Test func navigatingKeepsAirDropAndGoesBack() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "airdrop-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let browser = BrowserModel(initialURL: dir, restoresSession: false)
        browser.navigate(to: AirDropPage.url)
        #expect(AirDropPage.isPage(browser.currentURL))
        #expect(browser.tabs.first(where: { $0.id == browser.activeTabID })?.title == "AirDrop")
        browser.goBack()
        #expect(!HomePage.isHome(browser.currentURL))
    }
}
