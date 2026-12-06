import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Explorer como visor de archivos: «Mostrar en Finder» de otras apps abre Explorer.
/// Nunca toca el ajuste global de verdad: `DefaultFileViewer.store` es uno en memoria.
@Suite(.serialized) @MainActor
struct DefaultFileViewerTests {
    private func spin(_ seconds: Double = 0.5) async throws {
        _ = NSApplication.shared
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func folder(_ name: String, files: [String] = [], subfolders: [String] = []) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileViewer-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for sub in subfolders {
            try FileManager.default.createDirectory(at: url.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        for file in files { try Data("x".utf8).write(to: url.appendingPathComponent(file)) }
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "FV.\(UUID().uuidString)")! }

    /// Ajustes en memoria y la ventana de destino de las pruebas; todo se restaura al acabar.
    private func with(store: DefaultFileViewer.Store, front: BrowserModel? = nil,
                      _ body: () async throws -> Void) async rethrows {
        let oldStore = DefaultFileViewer.store, oldFront = DefaultFileViewer.front, oldOpen = DefaultFileViewer.openWindow
        defer {
            DefaultFileViewer.store = oldStore; DefaultFileViewer.front = oldFront; DefaultFileViewer.openWindow = oldOpen
            DefaultFileViewer.keepOwnRevealInFinder(false)
        }
        DefaultFileViewer.store = store
        if let front { DefaultFileViewer.front = { front } }
        try await body()
    }

    private func selectedNames(_ browser: BrowserModel) -> Set<String> {
        Set(browser.selection.map(\.lastPathComponent))
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double = 4) async throws {
        for _ in 0..<Int(seconds * 20) where !condition() { try await spin(0.05) }
    }

    // MARK: unitarias

    // De fábrica apagado (= Finder, como el original); en mi configuración, encendido.
    @Test func defaultsAreOriginalButMineIsOn() {
        let d = suite()
        #expect(!DefaultFileViewer.isOn(d))
        #expect(DefaultFileViewer.openIn(d) == .tab)
        #expect(DefaultSettings.mine[DefaultFileViewer.enabledKey] as? Bool == true)
    }

    // Las pruebas jamás escriben el ajuste global de macOS.
    @Test func testsNeverTouchTheRealSetting() {
        #expect(!DefaultSettings.isInstalledApp)
        DefaultFileViewer.store.write("x")
        let global = CFPreferencesCopyValue(DefaultFileViewer.systemKey as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        #expect(global != "x")
        DefaultFileViewer.store.write(nil)
    }

    // Un archivo → su carpeta con él seleccionado; una carpeta → se abre; una app (paquete) → se muestra.
    @Test func targetsForFilesFoldersAndPackages() {
        let folders: Set<String> = ["/a/carpeta"]
        let isFolder = { (url: URL) in folders.contains(url.path) }
        let targets = DefaultFileViewer.targets(for: [
            URL(fileURLWithPath: "/a/foto.jpg"), URL(fileURLWithPath: "/a/carpeta"),
            URL(fileURLWithPath: "/a/otra.png"), URL(fileURLWithPath: "/b/App.app"),
            URL(string: "https://example.com")!,
        ], isFolder: isFolder)
        #expect(targets == [
            .init(folder: URL(fileURLWithPath: "/a/"), select: [URL(fileURLWithPath: "/a/foto.jpg"), URL(fileURLWithPath: "/a/otra.png")]),
            .init(folder: URL(fileURLWithPath: "/a/carpeta"), select: []),
            .init(folder: URL(fileURLWithPath: "/b/"), select: [URL(fileURLWithPath: "/b/App.app")]),
        ])
    }

    private func argument() -> String? {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[DefaultFileViewer.systemKey] as? String
    }

    // Encender escribe Explorer; apagar vuelve al Finder; apagado no toca otro visor (Path Finder…).
    @Test func applyWritesAndRestores() async {
        let d = suite()
        await with(store: .memory()) {
            DefaultFileViewer.apply(d)
            #expect(DefaultFileViewer.store.read() == nil, "apagado no escribe nada")
            d.set(true, forKey: DefaultFileViewer.enabledKey)
            DefaultFileViewer.apply(d)
            #expect(DefaultFileViewer.isSystemDefault)
            #expect(argument() == DefaultFileViewer.finderID,
                    "el «Mostrar en Finder» de Explorer sigue yendo al Finder")
            d.set(false, forKey: DefaultFileViewer.enabledKey)
            DefaultFileViewer.apply(d)
            #expect(DefaultFileViewer.store.read() == nil)
            #expect(argument() == nil)
        }
        await with(store: .memory("com.cocoatech.PathFinder")) {
            DefaultFileViewer.apply(d)
            #expect(DefaultFileViewer.store.read() == "com.cocoatech.PathFinder", "no es nuestro: no se toca")
            #expect(DefaultFileViewer.otherViewer == "com.cocoatech.PathFinder")
        }
    }

    /// «Abrir documento» como el que manda macOS a la app del visor (`open -R`, «Mostrar en Finder»).
    private func openEvent(_ urls: [URL]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for url in urls {
            list.insert(NSAppleEventDescriptor(descriptorType: DescType(typeFileURL), data: url.dataRepresentation)!,
                        at: list.numberOfItems + 1)
        }
        event.setParam(list, forKeyword: keyDirectObject)
        return event
    }

    @Test func readsUrlsFromOpenEvent() {
        let urls = [URL(fileURLWithPath: "/a/foto.jpg"), URL(fileURLWithPath: "/b/doc con espacios.pdf")]
        #expect(DefaultFileViewer.urls(in: openEvent(urls)) == urls)
    }

    // MARK: completas (ventanas reales)

    // «Mostrar» un archivo con la ventana en otra carpeta → pestaña nueva en esa carpeta, archivo seleccionado.
    @Test func revealOpensTabAndSelectsFile() async throws {
        let home = try folder("home"), downloads = try folder("downloads", files: ["a.txt", "foto.jpg", "z.txt"])
        let browser = BrowserModel(initialURL: home, restoresSession: false, defaults: suite())
        try await with(store: .memory(), front: browser) {
            DefaultFileViewer.open([downloads.appendingPathComponent("foto.jpg")], defaults: suite())
            try await waitFor { !browser.selection.isEmpty }
            #expect(browser.tabs.count == 2, "pestaña nueva")
            #expect(browser.currentURL.resolvingSymlinksInPath().path == downloads.path)
            #expect(selectedNames(browser) == ["foto.jpg"])
            // Si ya está en esa carpeta, solo cambia la selección (sin otra pestaña).
            DefaultFileViewer.open([downloads.appendingPathComponent("z.txt")], defaults: suite())
            try await waitFor { selectedNames(browser) == ["z.txt"] }
            #expect(browser.tabs.count == 2)
            #expect(selectedNames(browser) == ["z.txt"])
            // Una carpeta se abre tal cual, sin selección.
            let sub = try folder("sub")
            DefaultFileViewer.open([sub], defaults: suite())
            try await spin(0.3)
            #expect(browser.currentURL.resolvingSymlinksInPath().path == sub.path)
            #expect(browser.selection.isEmpty)
        }
    }

    // Modo «ventana nueva»: ventana real de Explorer en la carpeta, con el archivo seleccionado.
    @Test func revealInNewWindow() async throws {
        let downloads = try folder("win", files: ["uno.txt", "dos.txt"])
        let d = suite()
        d.set(DefaultFileViewer.OpenIn.window.rawValue, forKey: DefaultFileViewer.openInKey)
        try await with(store: .memory()) {
            let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
            DefaultFileViewer.open([downloads.appendingPathComponent("dos.txt")], defaults: d)
            let window = try #require(try await TestWindows.window(at: downloads, excluding: before))
            defer { window.close() }
            let browser = try #require(KeyWindowFocus.shared.browser(for: window))
            try await waitFor { !browser.selection.isEmpty }
            #expect(browser.currentURL.resolvingSymlinksInPath().path == downloads.path)
            #expect(selectedNames(browser) == ["dos.txt"])
        }
    }

    /// Ventana real con 400 archivos: el último, mostrado desde otra app, queda a la vista.
    private func scrolls(in mode: FileViewMode) async throws {
        let names = (0..<400).map { String(format: "f%03d.txt", $0) }
        let big = try folder("big-\(mode.rawValue)", files: names)
        let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        WindowService.open(at: big)
        let window = try #require(try await TestWindows.window(at: big, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        browser.viewMode = mode
        try await waitFor { browser.items.count == 400 && !browser.isLoading }
        try await spin(0.5)
        func scrollOffset() -> CGFloat {
            views(NSScrollView.self, in: window.contentView!)
                .filter { $0.documentView != nil && $0.frame.width > 200 }
                .map(\.contentView.bounds.origin.y).max() ?? 0
        }
        #expect(scrollOffset() < 10, "empieza arriba")
        try await with(store: .memory(), front: browser) {
            DefaultFileViewer.open([big.appendingPathComponent("f399.txt")], defaults: suite())
            try await waitFor { !browser.selection.isEmpty }
            try await spin(0.8)
            #expect(selectedNames(browser) == ["f399.txt"])
            #expect(scrollOffset() > 200, "el archivo mostrado se queda fuera de la vista (\(mode))")
        }
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    @Test func revealScrollsList() async throws { try await scrolls(in: .list) }
    @Test func revealScrollsIcons() async throws { try await scrolls(in: .icons) }

    // MARK: flujo

    // Ajustes: encender → macOS manda «Mostrar» a Explorer → otra app pide mostrar un archivo
    // (llega por `application(_:open:)` como en la app de verdad) → Explorer lo enseña seleccionado
    // → apagar → vuelve el Finder.
    @Test func settingsToRevealFlow() async throws {
        let d = UserDefaults.standard
        let old = d.object(forKey: DefaultFileViewer.enabledKey)
        defer { d.set(old, forKey: DefaultFileViewer.enabledKey) }
        let home = try folder("flow-home"), downloads = try folder("flow-dl", files: ["descarga.pdf"])
        let browser = BrowserModel(initialURL: home, restoresSession: false, defaults: suite())
        try await with(store: .memory(), front: browser) {
            d.set(true, forKey: DefaultFileViewer.enabledKey)
            DefaultFileViewer.apply()
            #expect(DefaultFileViewer.isSystemDefault)
            // El mismo mensaje que manda macOS a Explorer, por el receptor que instala la app.
            OpenEventHandler.shared.handle(openEvent([downloads.appendingPathComponent("descarga.pdf")]),
                                           reply: NSAppleEventDescriptor.null())
            try await waitFor { !browser.selection.isEmpty }
            #expect(browser.currentURL.resolvingSymlinksInPath().path == downloads.path)
            #expect(selectedNames(browser) == ["descarga.pdf"])
            d.set(false, forKey: DefaultFileViewer.enabledKey)
            DefaultFileViewer.apply()
            #expect(!DefaultFileViewer.isSystemDefault, "apagado: el Finder vuelve a ser el visor")
        }
    }

    // La página de Ajustes existe en General y se dibuja con su vista previa.
    @Test func settingsPageRenders() throws {
        let host = NSHostingView(rootView: Form { DefaultFileViewerSection() }.frame(width: 600, height: 500))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.height > 100)
    }
}
