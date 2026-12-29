import AppKit
import Foundation
import Testing
@testable import NuFinder

@Suite(.serialized) @MainActor
struct DockMenuTests {
    private func groups(_ keys: [String]) -> [[DockMenuSettings.Entry]] {
        let defaults = UserDefaults(suiteName: TestDefaults.name("Dock\(keys.count)"))!
        for key in [DockMenuSettings.newWindowKey, DockMenuSettings.homeKey, DockMenuSettings.favoritesKey,
                    DockMenuSettings.disksKey, DockMenuSettings.recentsKey] { defaults.set(keys.contains(key), forKey: key) }
        return DockMenuSettings.groups(defaults: defaults, newWindow: URL(fileURLWithPath: "/usr"),
            favorites: { [.init(title: "Descargas", url: URL(fileURLWithPath: "/tmp"))] },
            disks: { [] }, recents: { [] })
    }

    @Test func allOffIsTheOriginalDock() {
        #expect(groups([]).isEmpty)
        #expect(DockMenu.shared.menu([]) == nil)
    }

    // Flujo: opciones encendidas → menú → elegir una favorita abre esa carpeta; el grupo vacío no sale.
    @Test func choosingAnEntryOpensItsFolder() throws {
        let menu = try #require(DockMenu.shared.menu(groups([DockMenuSettings.newWindowKey, DockMenuSettings.favoritesKey, DockMenuSettings.disksKey])))
        #expect(menu.items.filter { !$0.isSeparatorItem }.count == 3) // ventana nueva, título y favorita
        var opened: [URL] = []
        let original = DockMenu.shared.opener
        defer { DockMenu.shared.opener = original }
        DockMenu.shared.opener = { opened.append($0) }
        DockMenu.shared.open(try #require(menu.items.last))
        #expect(opened.map(\.path) == ["/tmp"])
    }

    // La app de verdad responde al Dock.
    @Test func theAppProvidesTheMenu() {
        UserDefaults.standard.set(true, forKey: DockMenuSettings.homeKey)
        #expect(AppDelegate().applicationDockMenu(NSApplication.shared)?.items.isEmpty == false)
        #expect(AppDelegate().responds(to: #selector(NSApplicationDelegate.applicationDockMenu(_:))))
    }
}
