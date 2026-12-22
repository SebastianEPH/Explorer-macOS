import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// «Red» de la barra lateral dentro de Explorer (antes abría la ventana Red del Finder).
/// Nunca se busca en la red ni se abre el Finder de verdad: `discover` y `finderOpener` se sustituyen.
extension SidebarClickSuites {
    @Suite(.serialized) @MainActor
    struct NetworkBrowserTests {
        private func spin(_ seconds: Double = 0.5) async throws {
            _ = NSApplication.shared
            try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        }

        private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
        }

        /// Sustituye la búsqueda en la red, el Finder y el ajuste; lo deja todo como estaba al terminar.
        @MainActor final class Fakes { var finder: [String] = []; var searches = 0 }

        private func withFakes(inExplorer: Bool?, _ body: (Fakes) async throws -> Void) async rethrows {
            let d = UserDefaults.standard
            let old = d.object(forKey: NetworkBrowserSettings.inExplorerKey)
            let oldDiscover = NetworkNeighborhood.discover, oldFinder = SidebarExtras.finderOpener
            let fakes = Fakes()
            NetworkNeighborhood.discover = { update in
                fakes.searches += 1
                update([NeighborComputer(name: "NAS-Prueba", endpoint: nil)])
                return {}
            }
            SidebarExtras.finderOpener = { fakes.finder.append($0) }
            defer {
                d.set(old, forKey: NetworkBrowserSettings.inExplorerKey)
                NetworkNeighborhood.discover = oldDiscover
                SidebarExtras.finderOpener = oldFinder
            }
            d.set(inExplorer, forKey: NetworkBrowserSettings.inExplorerKey)
            try await body(fakes)
        }

        private func openWindow() async throws -> (NSWindow, BrowserModel) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("NetBrowser-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            _ = NSApplication.shared
            let before = Set(NSApp.windows.map(ObjectIdentifier.init))
            WindowService.open(at: root)
            try await spin(1)
            let window = try #require(try await TestWindows.window(at: root, excluding: before))
            window.makeKeyAndOrderFront(nil)
            try await spin(0.8)
            return (window, try #require(KeyWindowFocus.shared.browser(for: window)))
        }

        // MARK: unitarias

        // Sin tocar = la ventana del Finder (como antes); en mi configuración, dentro de Explorer.
        @Test func defaults() {
            let d = UserDefaults(suiteName: "NB.\(UUID().uuidString)")!
            #expect(!NetworkBrowserSettings.isOn(d))
            #expect(DefaultSettings.mine[NetworkBrowserSettings.inExplorerKey] as? Bool == true)
        }

        // Lo que devuelve `smbutil view`: solo carpetas (nada de IPC$ ni impresoras), con espacios en el nombre.
        @Test func parsesSharedFolders() {
            let text = """
            Share                                           Type    Comments
            -------------------------------
            Pictures                                        Disk
            Mis Documentos                                  Disk    Carpeta de Ana
            IPC$                                            Pipe    IPC Service (Samba)
            Impresora                                       Printer
            ADMIN$                                          Disk
            4 shares listed
            """
            #expect(SMBShareList.parse(text) == ["Pictures", "Mis Documentos"])
            #expect(SMBShareList.parse("").isEmpty)
        }

        // El mismo equipo sale una vez por cada interfaz: una sola fila, ordenadas, este Mac al final.
        @Test func computersAreUniqueAndSorted() {
            let me = Host.current().localizedName ?? "Este Mac"
            let found = ["zeta", me, "Alfa", "zeta"].map { NeighborComputer(name: $0, endpoint: nil) }
            #expect(NetworkNeighborhood.unique(found).map(\.name) == ["Alfa", "zeta", me])
        }

        // MARK: completas

        // «Red» es una página de la ventana, no una hoja: no tapa nada, sale en la pestaña y se vuelve atrás.
        @Test func networkIsAPageInsideTheWindow() async throws {
            try await withFakes(inExplorer: true) { fakes in
                let (window, browser) = try await openWindow()
                defer { window.close() }
                let start = browser.currentURL
                browser.navigate(to: NetworkPage.url)
                try await spin(1)
                #expect(window.attachedSheet == nil, "Red no debe abrir una hoja")
                #expect(NetworkPage.isPage(browser.currentURL))
                #expect(browser.tabs.first { $0.id == browser.activeTabID }?.title == String(localized: "Network"))
                #expect(fakes.searches >= 1, "al abrirse busca equipos en la red")
                browser.goBack()
                try await spin(0.5)
                #expect(browser.currentURL.path == start.path)
            }
        }

        // MARK: flujo (cada clic en su propio proceso, ver `SidebarClicker`)

        // Ajuste encendido → clic en «Red» de la barra lateral → página dentro de la ventana, sin abrir el Finder.
        @Test func clickingNetworkOpensItInsideExplorer() async {
            await #expect(processExitsWith: .success) {
                try await Task { @MainActor in
                    UserDefaults.standard.register(defaults: [NetworkBrowserSettings.inExplorerKey: true])
                    var finder: [String] = []
                    SidebarExtras.finderOpener = { finder.append($0) }
                    NetworkNeighborhood.discover = { update in update([NeighborComputer(name: "NAS-Prueba", endpoint: nil)]); return {} }
                    // 0 = AirDrop, 1 = Red (tras los discos)
                    let (window, _) = try await SidebarClicker.click(locationsOffset: SidebarClicker.volumes.count + 1)
                    let browser = KeyWindowFocus.shared.browser(for: window)
                    exit(window.attachedSheet == nil && browser.map { NetworkPage.isPage($0.currentURL) } == true && finder.isEmpty ? 0 : 1)
                }.value
            }
        }

        // Ajuste apagado → como antes: la ventana Red del Finder, sin hoja.
        @Test func turnedOffOpensFinderNetwork() async {
            await #expect(processExitsWith: .success) {
                try await Task { @MainActor in
                    UserDefaults.standard.register(defaults: [NetworkBrowserSettings.inExplorerKey: false])
                    var finder: [String] = []
                    SidebarExtras.finderOpener = { finder.append($0) }
                    let (window, _) = try await SidebarClicker.click(locationsOffset: SidebarClicker.volumes.count + 1)
                    exit(window.attachedSheet == nil && finder == ["Network"] ? 0 : 1)
                }.value
            }
        }
    }
}
