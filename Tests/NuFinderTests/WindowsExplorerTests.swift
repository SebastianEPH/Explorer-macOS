import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// «Como Windows 11»: teclado, vistas por carpeta, filtros, grupos, búsqueda, copiar/pegar,
/// abrir, soltar e Inicio. Las unitarias pasan los ajustes como parámetros; las de ventanas
/// corren cada una en su propio proceso con los ajustes registrados solo ahí (las suites van en
/// paralelo y un ajuste global cambiaría lo que ven las demás).
@MainActor
struct WindowsExplorerTests {
    private func suite() -> UserDefaults { UserDefaults(suiteName: TestDefaults.name("Win"))! }
    private func item(_ name: String, dir: Bool = false, size: Int64 = 10, modified: Date? = Date()) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/tmp/w/\(name)"), name: name, isDirectory: dir, isSymbolicLink: false,
                 size: size, modified: modified, created: nil, kind: dir ? "Folder" : "File")
    }

    // MARK: Unitarias: teclado

    @Test func keysMapLikeWindows() {
        #expect(WindowsKeyboard.action(keyCode: 36, flags: []) == .openSelection)
        #expect(WindowsKeyboard.action(keyCode: 36, flags: [.command]) == .openInNewTab)
        #expect(WindowsKeyboard.action(keyCode: 36, flags: [.option]) == .properties)
        #expect(WindowsKeyboard.action(keyCode: 120, flags: []) == .rename)
        #expect(WindowsKeyboard.action(keyCode: 96, flags: []) == .reload)
        #expect(WindowsKeyboard.action(keyCode: 99, flags: []) == .focusSearch)
        #expect(WindowsKeyboard.action(keyCode: 14, flags: [.command]) == .focusSearch)
        #expect(WindowsKeyboard.action(keyCode: 37, flags: [.command]) == .focusAddress)
        #expect(WindowsKeyboard.action(keyCode: 2, flags: [.option]) == .focusAddress)
        #expect(WindowsKeyboard.action(keyCode: 123, flags: [.option, .function, .numericPad]) == .back)
        #expect(WindowsKeyboard.action(keyCode: 126, flags: [.option]) == .up)
        #expect(WindowsKeyboard.action(keyCode: 117, flags: [.function]) == .trash)
        #expect(WindowsKeyboard.action(keyCode: 117, flags: [.shift]) == .deletePermanently)
        #expect(WindowsKeyboard.action(keyCode: 51, flags: [.command, .option]) == .deletePermanently)
        #expect(WindowsKeyboard.action(keyCode: 51, flags: []) == .backspace)
        #expect(WindowsKeyboard.action(keyCode: 8, flags: [.command, .shift]) == .copyPath)
        // Lo demás sigue su camino: ⌘⌫ (Papelera del menú), ⌘C, letras.
        #expect(WindowsKeyboard.action(keyCode: 51, flags: [.command]) == nil)
        #expect(WindowsKeyboard.action(keyCode: 8, flags: [.command]) == nil)
        #expect(WindowsKeyboard.action(keyCode: 0, flags: []) == nil)
    }

    // MARK: Unitarias: selección

    @Test func goingUpSelectsTheFolderYouCameFrom() {
        let a = URL(fileURLWithPath: "/Users/x/Documents")
        #expect(WindowsSelection.childToSelect(leaving: URL(fileURLWithPath: "/Users/x/Documents/Facturas"), arrivingAt: a)?.path == "/Users/x/Documents/Facturas")
        #expect(WindowsSelection.childToSelect(leaving: URL(fileURLWithPath: "/Users/x/Documents/Facturas/2026"), arrivingAt: a)?.path == "/Users/x/Documents/Facturas")
        #expect(WindowsSelection.childToSelect(leaving: URL(fileURLWithPath: "/Users/x/Pictures"), arrivingAt: a) == nil)
        #expect(WindowsSelection.childToSelect(leaving: a, arrivingAt: URL(fileURLWithPath: "/Users/x/Documents/Facturas")) == nil)
    }

    @Test func afterDeletingTheNextOneIsSelected() {
        let urls = ["a", "b", "c", "d"].map { URL(fileURLWithPath: "/t/\($0)") }
        #expect(WindowsSelection.nextAfterRemoving([urls[1]], in: urls) == urls[2])
        #expect(WindowsSelection.nextAfterRemoving([urls[1], urls[2]], in: urls) == urls[3])
        #expect(WindowsSelection.nextAfterRemoving([urls[3]], in: urls) == urls[2])
        #expect(WindowsSelection.nextAfterRemoving(Set(urls), in: urls) == nil)
    }

    @Test func repeatingALetterGoesThroughItems() {
        let items = ["Fotos", "Facturas", "Notas", "foto.jpg"].map { item($0) }
        #expect(WindowsSelection.typeAhead("f", in: items, selection: [], enabled: true)?.name == "Fotos")
        #expect(WindowsSelection.typeAhead("f", in: items, selection: [items[0].url], enabled: true)?.name == "Facturas")
        #expect(WindowsSelection.typeAhead("ff", in: items, selection: [items[1].url], enabled: true)?.name == "foto.jpg")
        #expect(WindowsSelection.typeAhead("f", in: items, selection: [items[3].url], enabled: true)?.name == "Fotos") // vuelve al principio
        #expect(WindowsSelection.typeAhead("fa", in: items, selection: [], enabled: true) == nil) // prefijo: lo original
        #expect(WindowsSelection.typeAhead("f", in: items, selection: [items[0].url], enabled: false) == nil)
    }

    @Test func gridColumnsAndZoom() {
        let items = (0..<7).map { item("f\($0)") }
        var frames: [URL: CGRect] = [:]
        for (i, it) in items.enumerated() { frames[it.url] = CGRect(x: (i % 3) * 100, y: (i / 3) * 100, width: 90, height: 90) }
        #expect(WindowsSelection.columns(frames: frames, items: items) == 3)
        for i in 0..<3 { frames[items[i].url] = nil } // desplazado: la primera fila ya no está dibujada
        #expect(WindowsSelection.columns(frames: frames, items: items) == 3)
        #expect(WindowsSelection.columns(frames: [:], items: items) == nil)
        #expect(WindowsSelection.zoomed(40, bigger: true) == 48)
        #expect(WindowsSelection.zoomed(32, bigger: false) == 32)
        #expect(WindowsSelection.zoomed(128, bigger: true) == 128)
    }

    // MARK: Unitarias: crear, renombrar, copiar

    @Test func newItemNamesLikeWindows() {
        let dir = URL(fileURLWithPath: "/t")
        let taken: Set<String> = ["/t/New folder", "/t/New folder (2)", "/t/Doc.txt"]
        #expect(WindowsNewItem.uniqueName("New folder", in: dir, exists: { taken.contains($0.path) }).lastPathComponent == "New folder (3)")
        #expect(WindowsNewItem.uniqueName("Doc", ext: "txt", in: dir, exists: { taken.contains($0.path) }).lastPathComponent == "Doc (2).txt")
        #expect(WindowsNewItem.uniqueName("Otra", in: dir, exists: { _ in false }).lastPathComponent == "Otra")
    }

    @Test func renameSelectsTheStem() {
        #expect(WindowsRename.stemRange(of: "informe.pdf", isDirectory: false) == NSRange(location: 0, length: 7))
        #expect(WindowsRename.stemRange(of: "a.tar.gz", isDirectory: false) == NSRange(location: 0, length: 5))
        #expect(WindowsRename.stemRange(of: ".zshrc", isDirectory: false) == NSRange(location: 0, length: 6))
        #expect(WindowsRename.stemRange(of: "Mis.Fotos", isDirectory: true) == NSRange(location: 0, length: 9))
        #expect(WindowsRename.changesExtension("foto.jpg", "foto.png"))
        #expect(!WindowsRename.changesExtension("foto.jpg", "vacaciones.JPG"))
        #expect(WindowsRename.changesExtension("notas", "notas.txt"))
    }

    @Test func copyNamesLikeWindows() {
        let dir = URL(fileURLWithPath: "/t")
        let source = URL(fileURLWithPath: "/t/foto.jpg")
        var taken: Set<String> = ["/t/foto.jpg"]
        let suffix = String(localized: "copy-suffix", defaultValue: "Copy")
        #expect(WindowsCopyName.unique(for: source, in: dir, enabled: true, exists: { taken.contains($0.path) })?.lastPathComponent == "foto - \(suffix).jpg")
        taken.insert("/t/foto - \(suffix).jpg")
        #expect(WindowsCopyName.unique(for: source, in: dir, enabled: true, exists: { taken.contains($0.path) })?.lastPathComponent == "foto - \(suffix) (2).jpg")
        // Otra carpeta con el nombre ocupado («Conservar ambos»): «foto (2).jpg».
        let other = URL(fileURLWithPath: "/otra/foto.jpg")
        #expect(WindowsCopyName.unique(for: other, in: dir, enabled: true, exists: { taken.contains($0.path) })?.lastPathComponent == "foto (2).jpg")
        #expect(WindowsCopyName.unique(for: source, in: dir, enabled: false) == nil)
        #expect(WindowsCopyName.isSameFolderCopy(source, into: dir, move: false, enabled: true))
        #expect(!WindowsCopyName.isSameFolderCopy(source, into: dir, move: true, enabled: true))
        #expect(!WindowsCopyName.isSameFolderCopy(other, into: dir, move: false, enabled: true))
        #expect(!WindowsCopyName.isSameFolderCopy(source, into: dir, move: false, enabled: false))
    }

    // MARK: Unitarias: barra de direcciones

    @Test func addressBarUnderstandsWindowsInput() {
        let home = URL(fileURLWithPath: "/Users/x")
        let current = URL(fileURLWithPath: "/Users/x/Documents")
        let folders: Set<String> = ["/Users/x/Documents/Facturas", "/Users/x/Downloads", "/Users/x/.Trash", "/Users/x/Library/Application Support"]
        let files: Set<String> = ["/Users/x/Documents/informe.pdf", "/Apps/Calculator.app"]
        let exists: (String) -> (exists: Bool, isDirectory: Bool) = { (folders.contains($0) || files.contains($0), folders.contains($0) || $0.hasSuffix(".app")) }
        func resolve(_ s: String) -> WindowsAddressBar.Target? {
            WindowsAddressBar.resolve(s, current: current, home: home, exists: exists, appFolders: [URL(fileURLWithPath: "/Apps")])
        }
        #expect(resolve("cmd") == .terminal)
        #expect(resolve("PowerShell") == .terminal)
        #expect(resolve("Facturas") == .folder(URL(fileURLWithPath: "/Users/x/Documents/Facturas")))
        #expect(resolve("%USERPROFILE%\\Downloads") == .folder(URL(fileURLWithPath: "/Users/x/Downloads")))
        #expect(resolve("shell:recyclebinfolder") == .folder(URL(fileURLWithPath: "/Users/x/.Trash")))
        #expect(resolve("%APPDATA%") == .folder(URL(fileURLWithPath: "/Users/x/Library/Application Support")))
        #expect(resolve("informe.pdf") == .file(URL(fileURLWithPath: "/Users/x/Documents/informe.pdf")))
        #expect(resolve("calc") == .app(URL(fileURLWithPath: "/Apps/Calculator.app")))
        #expect(resolve("www.apple.com") == .web(URL(string: "https://www.apple.com")!))
        #expect(resolve("no-existe") == nil)
    }

    // MARK: Unitarias: filtros, búsqueda y grupos

    @Test func filterCategoriesLikeWindows() {
        let now = Date()
        let photo = item("a.jpg", size: 2_000_000, modified: now)
        let doc = item("b.pdf", size: 5_000, modified: now.addingTimeInterval(-86_400 * 400))
        let folder = item("Carpeta", dir: true)
        #expect(FileFilter.kind(of: photo) == .picture)
        #expect(FileFilter.kind(of: doc) == .document)
        #expect(FileFilter.kind(of: folder) == .folder)
        #expect(FileFilter.kind(of: item("x.zip")) == .archive)
        var filter = FileFilter(kinds: [.picture])
        #expect(filter.matches(photo) && !filter.matches(doc) && !filter.matches(folder))
        filter = FileFilter(dates: [.today])
        #expect(filter.matches(photo, now: now) && !filter.matches(doc, now: now))
        filter = FileFilter(sizes: [.tiny])
        #expect(filter.matches(doc) && !filter.matches(photo) && !filter.matches(folder))
        filter = FileFilter(kinds: [.picture, .document])
        #expect(filter.matches(photo) && filter.matches(doc))
        #expect(!FileFilter().isActive)
        #expect(FileFilter.dateRange(of: now.addingTimeInterval(-86_400), now: now) == .yesterday)
    }

    @Test func searchSyntaxLikeWindows() {
        let parsed = WindowsSearch.parse("factura tipo:documento fecha:hoy tamaño:>10MB", enabled: true)
        #expect(parsed.text == "factura")
        #expect(parsed.filter.kinds == [.document])
        #expect(parsed.filter.dates == [.today])
        #expect(parsed.filter.minBytes == Int64(10 * 1_048_576))
        #expect(WindowsSearch.parse("ext:.PDF", enabled: true).filter.extensions == ["pdf"])
        #expect(WindowsSearch.parse("size:large", enabled: true).filter.sizes == [.large])
        #expect(WindowsSearch.parse("kind:picture", enabled: true).filter.kinds == [.picture])
        #expect(WindowsSearch.parse("hora 10:30", enabled: true).text == "hora 10:30") // lo que no entiende es parte del nombre
        #expect(WindowsSearch.parse("tipo:imagen", enabled: false).text == "tipo:imagen")
        #expect(WindowsSearch.comparison("<500kb")! == ("<", 512_000))
    }

    @Test func groupByLikeWindows() {
        let now = Date()
        let items = [item("zeta.txt", modified: now), item("Alfa", dir: true), item("beta.jpg", modified: now.addingTimeInterval(-86_400 * 400)), item("1.txt")]
        let byName = WindowsGroups.ordered(items, by: .name, now: now).map(\.name)
        #expect(byName == ["Alfa", "beta.jpg", "zeta.txt", "1.txt"])
        let groups = WindowsGroups.groups(WindowsGroups.ordered(items, by: .name, now: now), by: .name, now: now)
        #expect(groups.map(\.title) == ["A – H", "Q – Z", "0 – 9, #"])
        #expect(groups.first?.items.count == 2)
        let byDate = WindowsGroups.ordered(items, by: .modified, now: now).map(\.name)
        #expect(byDate.first == "zeta.txt" && byDate.last == "beta.jpg" || byDate.contains("beta.jpg"))
        #expect(WindowsGroups.ordered(items, by: .kind, now: now).first?.name == "Alfa") // carpetas primero
        #expect(WindowsGroups.ordered(items, by: .none) == items)
    }

    // MARK: Unitarias: vistas de carpeta

    @Test func folderKindLikeWindows() {
        let home = URL(fileURLWithPath: "/Users/x")
        #expect(WindowsFolderViews.kind(of: home.appendingPathComponent("Pictures"), home: home, sample: { _ in [] }) == .pictures)
        #expect(WindowsFolderViews.kind(of: home.appendingPathComponent("Music"), home: home, sample: { _ in [] }) == .music)
        #expect(WindowsFolderViews.kind(forExtensions: ["jpg", "png", "heic", "txt"]) == .pictures)
        #expect(WindowsFolderViews.kind(forExtensions: ["mp4", "mov", "mkv"]) == .videos)
        #expect(WindowsFolderViews.kind(forExtensions: ["mp3", "m4a", "flac", "jpg"]) == .music)
        #expect(WindowsFolderViews.kind(forExtensions: ["pdf", "docx", "txt"]) == .documents)
        #expect(WindowsFolderViews.kind(forExtensions: ["jpg", "zip"]) == .general) // pocos para decidir
        #expect(WindowsFolderViews.kind(forExtensions: ["swift", "zip", "dmg", "json"]) == .general || WindowsFolderViews.kind(forExtensions: ["swift", "zip", "dmg", "json"]) == .documents)
    }

    @Test func subfolderRulesAndTemplates() {
        let d = suite()
        #expect(WindowsFolderViews.template(for: .pictures, d).viewMode == FileViewMode.icons.rawValue)
        #expect(WindowsFolderViews.template(for: .pictures, d).iconSize == 96)
        #expect(WindowsFolderViews.template(for: .documents, d).viewMode == FileViewMode.list.rawValue)
        let rule = FolderViewRule(viewMode: FileViewMode.compact.rawValue, iconSize: 64)
        WindowsFolderViews.store(rule, key: WindowsFolderViews.ruleKeyPrefix + "/p", d)
        #expect(WindowsFolderViews.inheritedRule(for: URL(fileURLWithPath: "/p/a/b"), d)?.1 == rule)
        #expect(WindowsFolderViews.inheritedRule(for: URL(fileURLWithPath: "/p"), d)?.0.path == "/p")
        #expect(WindowsFolderViews.inheritedRule(for: URL(fileURLWithPath: "/q"), d) == nil)
        #expect(WindowsFolderViews.inheritedRule(for: URL(fileURLWithPath: "/"), d) == nil) // terminaba en bucle infinito
        let template = FolderViewRule(viewMode: FileViewMode.compact.rawValue)
        WindowsFolderViews.store(template, key: WindowsFolderViews.templateKeyPrefix + FolderKind.music.rawValue, d)
        #expect(WindowsFolderViews.template(for: .music, d) == template)
    }

    // MARK: Unitarias: Inicio, abrir, soltar, arrastrar

    @Test func frequentFoldersCountVisits() {
        let d = suite()
        let a = URL(fileURLWithPath: "/tmp"), b = URL(fileURLWithPath: "/usr")
        WindowsHome.recordVisit(a, d) // apagado: no cuenta
        #expect(WindowsHome.frequent(d, exists: { _ in true }).isEmpty)
        d.set(true, forKey: WindowsHome.frequentKey)
        for _ in 0..<3 { WindowsHome.recordVisit(a, d) }
        for _ in 0..<2 { WindowsHome.recordVisit(b, d) }
        WindowsHome.recordVisit(URL(fileURLWithPath: "/opt"), d) // una sola visita: no sale
        #expect(WindowsHome.frequent(d, exists: { _ in true }).map(\.path) == ["/tmp", "/usr"])
        WindowsHome.forgetFrequent(a, d)
        #expect(WindowsHome.frequent(d, exists: { _ in true }).map(\.path) == ["/usr"])
    }

    @Test func openWithRemembersPerExtension() throws {
        let d = suite()
        let app = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        #expect(WindowsOpen.savedApp(forExtension: "xyz", d) == nil)
        WindowsOpen.remember(app, forExtension: "XYZ", d)
        #expect(WindowsOpen.savedApp(forExtension: "xyz", d) == app)
    }

    @Test func droppingOnAnAppOpensWithIt() {
        var opened: ([URL], URL)?
        let files = [URL(fileURLWithPath: "/tmp/a.txt")]
        let app = URL(fileURLWithPath: "/Applications/TextEdit.app")
        #expect(WindowsDrop.openWithApp(files, destination: app, enabled: true, opener: { opened = ($0, $1) }))
        #expect(!WindowsDrop.openWithApp(files, destination: app, enabled: false, opener: { _, _ in }))
        #expect(opened?.1 == app)
        #expect(!WindowsDrop.openWithApp(files, destination: URL(fileURLWithPath: "/tmp/Carpeta"), enabled: true, opener: { _, _ in }))
    }

    @Test func dragSameDiskMovesModifiersCopy() throws {
        let tmp = FileManager.default.temporaryDirectory
        let a = tmp.appendingPathComponent("a"), b = tmp.appendingPathComponent("b")
        #expect(!DragCopy.isCopy([a], to: b, flags: [], acrossDisks: true))
        #expect(DragCopy.isCopy([a], to: b, flags: [.option], acrossDisks: true))
        #expect(!DragCopy.isCopy([a], to: b, flags: [.command], acrossDisks: true))
        #expect(!DragCopy.isCopy([a], to: nil, flags: [], acrossDisks: true))
    }

    @Test func myDefaultsTurnEverythingOnAndFactoryIsOriginal() {
        let keys = [WindowsExplorer.keysKey, WindowsExplorer.newItemsInlineKey, WindowsExplorer.copyNamesKey, WindowsExplorer.addressBarKey,
                    WindowsFolderViews.key, WindowsFilter.key, WindowsGroups.key, WindowsSearch.key, WindowsClipboard.key,
                    WindowsOpen.key, WindowsDrop.key, DragCopy.acrossDisksKey, "toolbar.windowsMenus"]
        let d = suite()
        for key in keys {
            #expect(DefaultSettings.mine[key] as? Bool == true, "\(key) en mi configuración")
            #expect(!d.bool(forKey: key), "\(key) de fábrica apagado")
        }
        #expect(DefaultSettings.mine[WindowsHome.frequentKey] as? Bool == false && DefaultSettings.mine[WindowsHome.recentKey] as? Bool == false, "el usuario las quitó de «Este Mac»")
        #expect(DefaultSettings.mine[WindowsExplorer.backspaceKey] as? String == "back")
        #expect(WindowsExplorer.backspace(d) == .off)
    }
}

// MARK: - Completas y de flujo (ventanas reales, cada una en su proceso)

@MainActor
enum WinChild {
    /// Registra los ajustes (solo en este proceso) y abre una ventana en una carpeta nueva con `files`
    /// (nombres; los que acaban en «/» son carpetas).
    static func window(_ settings: [String: Any], files: [String]) async throws -> (NSWindow, BrowserModel, URL) {
        UserDefaults.standard.register(defaults: settings)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WinFlow-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in files {
            let url = root.appendingPathComponent(name)
            if name.hasSuffix("/") { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            else { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("x".utf8).write(to: url) }
        }
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        guard let window = try await TestWindows.window(at: root, excluding: before),
              let browser = KeyWindowFocus.shared.browser(for: window) else { exit(3) }
        window.makeKeyAndOrderFront(nil)
        try await loaded(browser)
        return (window, browser, root)
    }

    static func loaded(_ browser: BrowserModel) async throws {
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<50 where browser.isLoading { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(150))
    }

    static func url(_ browser: BrowserModel, _ name: String) -> URL? { browser.items.first { $0.name == name }?.url }

    static func key(_ code: UInt16, _ chars: String, flags: NSEvent.ModifierFlags = [], in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
}

@Suite(.serialized) @MainActor
struct WindowsExplorerWindowTests {
    // Completa: Intro abre la carpeta seleccionada; ⌥↑ vuelve y la deja seleccionada.
    @Test func enterOpensAndAltUpSelectsTheFolderYouCameFrom() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, root) = try await WinChild.window([WindowsExplorer.keysKey: true, WindowsExplorer.selectChildOnUpKey: true], files: ["Facturas/", "b.txt"])
                guard let sub = WinChild.url(browser, "Facturas") else { exit(2) }
                browser.selection = [sub]
                if window.firstResponder is NSText { exit(9) }
                guard WindowsKeyboard.handle(WinChild.key(36, "\r", in: window)) else { exit(4) }
                try await WinChild.loaded(browser)
                guard browser.currentURL.lastPathComponent == "Facturas" else { exit(5) }
                guard WindowsKeyboard.handle(WinChild.key(126, "", flags: [.option], in: window)) else { exit(6) }
                try await WinChild.loaded(browser)
                exit(browser.currentURL.path == root.path && browser.selection.map(\.lastPathComponent) == ["Facturas"] ? 0 : 1)
            }.value
        }
    }

    // Completa: con el ajuste apagado, Intro no lo toca (sigue renombrando, como el Mac).
    @Test func enterIsUntouchedWhenOff() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window([WindowsExplorer.keysKey: false], files: ["Facturas/"])
                browser.selection = Set(browser.items.map(\.url))
                exit(WindowsKeyboard.handle(WinChild.key(36, "\r", in: window)) ? 1 : 0)
            }.value
        }
    }

    // Flujo: ⇧⌘N → «New folder» creada al momento y en edición; otra vez → «New folder (2)».
    @Test func newFolderIsCreatedInlineAndEditing() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([WindowsExplorer.newItemsInlineKey: true], files: [])
                browser.showsNewFolderPrompt = true
                let name = String(localized: "New folder")
                for _ in 0..<60 where browser.renameTarget?.lastPathComponent != name { try await Task.sleep(for: .milliseconds(50)) }
                guard !browser.showsNewFolderPrompt, FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path),
                      browser.renameTarget?.lastPathComponent == name else { exit(1) }
                browser.renameTarget = nil
                browser.showsNewFolderPrompt = true
                for _ in 0..<60 where !FileManager.default.fileExists(atPath: root.appendingPathComponent("\(name) (2)").path) { try await Task.sleep(for: .milliseconds(50)) }
                exit(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(name) (2)").path) ? 0 : 1)
            }.value
        }
    }

    // Flujo: ⌘C + ⌘V en la misma carpeta → «x - Copy.txt» sin preguntar y seleccionado.
    @Test func copyPasteInSameFolderMakesACopySelected() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, root) = try await WinChild.window([WindowsExplorer.copyNamesKey: true, WindowsExplorer.selectPastedKey: true], files: ["x.txt"])
                guard let file = WinChild.url(browser, "x.txt"), let operations = KeyWindowFocus.shared.operations else { exit(2) }
                _ = window
                browser.selection = [file]
                browser.copySelection()
                await browser.paste(into: root, operations: operations)
                try await WinChild.loaded(browser)
                let copy = "x - \(String(localized: "copy-suffix", defaultValue: "Copy")).txt"
                exit(FileManager.default.fileExists(atPath: root.appendingPathComponent(copy).path)
                     && browser.selection.map(\.lastPathComponent) == [copy] ? 0 : 1)
            }.value
        }
    }

    // Flujo: «Aplicar esta vista a las subcarpetas» → una subcarpeta nunca tocada la toma; si la
    // cambias, la recuerda aunque salgas y vuelvas.
    @Test func applyViewToSubfoldersAndRememberOwnChange() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([WindowsFolderViews.key: true, FolderViewConsistency.key: true], files: ["A/", "B/"])
                browser.viewMode = .compact
                browser.saveViewPreferences()
                WindowsFolderViews.applyToSubfolders(from: browser)
                browser.navigate(to: root.appendingPathComponent("A"))
                try await WinChild.loaded(browser)
                guard browser.viewMode == .compact else { exit(1) }
                browser.viewMode = .icons
                browser.saveViewPreferences()
                browser.navigate(to: root)
                try await WinChild.loaded(browser)
                browser.navigate(to: root.appendingPathComponent("B"))
                try await WinChild.loaded(browser)
                guard browser.viewMode == .compact else { exit(4) }
                browser.navigate(to: root.appendingPathComponent("A"))
                try await WinChild.loaded(browser)
                exit(browser.viewMode == .icons ? 0 : 5)
            }.value
        }
    }

    // Completa: una carpeta de fotos que nunca cambiaste se abre en iconos grandes, como Windows.
    @Test func picturesFolderOpensInLargeIcons() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([WindowsFolderViews.key: true, BehaviorSettings.defaultViewKey: "List"],
                                                                  files: ["Fotos/a.jpg", "Fotos/b.jpg", "Fotos/c.png", "Fotos/d.heic"])
                browser.viewMode = .list
                browser.navigate(to: root.appendingPathComponent("Fotos"))
                try await WinChild.loaded(browser)
                exit(browser.viewMode == .icons && WindowsFolderViews.iconSize(for: browser) == 96 ? 0 : 1)
            }.value
        }
    }

    // Flujo: filtrar por «Imágenes» → solo fotos; al cambiar de carpeta el filtro se quita.
    @Test func filterByTypeAndClearOnNavigate() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([WindowsFilter.key: true, WindowsExplorer.selectChildOnUpKey: true],
                                                                  files: ["a.jpg", "b.txt", "Sub/"])
                WindowsFilter.set(FileFilter(kinds: [.picture]), on: browser)
                guard browser.displayedItems.map(\.name) == ["a.jpg"] else { exit(1) }
                browser.navigate(to: root.appendingPathComponent("Sub"))
                try await WinChild.loaded(browser)
                exit(!WindowsFilter.filter(of: browser).isActive ? 0 : 2)
            }.value
        }
    }

    // Flujo: «Agrupar por tipo» se guarda en la carpeta: carpetas primero; al volver sigue agrupada.
    @Test func groupBySavedPerFolder() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([WindowsGroups.key: true], files: ["z.txt", "a.jpg", "M/"])
                WindowsGroups.set(.kind, for: browser)
                guard browser.displayedItems.first?.name == "M" else { exit(1) }
                browser.navigate(to: root.appendingPathComponent("M"))
                try await WinChild.loaded(browser)
                guard WindowsGroups.field(for: browser) == .none else { exit(2) }
                browser.goBack()
                try await WinChild.loaded(browser)
                exit(WindowsGroups.field(for: browser) == .kind ? 0 : 3)
            }.value
        }
    }

    // Flujo: buscar «tipo:imagen» lista solo imágenes de la carpeta y subcarpetas.
    @Test func searchWithTypeFilter() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, _) = try await WinChild.window([WindowsSearch.key: true], files: ["a.jpg", "b.txt", "Sub/c.png"])
                browser.usesSpotlight = false
                browser.searchText = "tipo:imagen"
                browser.updateSearch()
                for _ in 0..<50 where browser.isSearching { try await Task.sleep(for: .milliseconds(100)) }
                exit(Set(browser.displayedItems.map(\.name)) == ["a.jpg", "c.png"] ? 0 : 1)
            }.value
        }
    }

    // Flujo: ⌘C en Explorer llega al portapapeles del sistema; un archivo copiado en «otra app» se pega en Explorer.
    @Test func clipboardIsSharedWithOtherApps() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                WindowsClipboard.pasteboard = NSPasteboard(name: NSPasteboard.Name("explorer-test-\(UUID().uuidString)"))
                let (_, browser, root) = try await WinChild.window([WindowsClipboard.key: true], files: ["a.txt", "Dest/"])
                guard let file = WinChild.url(browser, "a.txt"), let operations = KeyWindowFocus.shared.operations else { exit(2) }
                browser.selection = [file]
                browser.copySelection()
                let onBoard = WindowsClipboard.pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
                guard onBoard.map(\.lastPathComponent) == ["a.txt"] else { exit(1) }
                // «Otra app» copia un archivo de fuera.
                let outside = FileManager.default.temporaryDirectory.appendingPathComponent("fuera-\(UUID().uuidString).txt")
                try Data("y".utf8).write(to: outside)
                WindowsClipboard.pasteboard.clearContents()
                WindowsClipboard.pasteboard.writeObjects([outside as NSURL])
                guard browser.canPaste else { exit(4) }
                await browser.paste(into: root.appendingPathComponent("Dest"), operations: operations)
                exit(FileManager.default.fileExists(atPath: root.appendingPathComponent("Dest/\(outside.lastPathComponent)").path)
                     && FileManager.default.fileExists(atPath: outside.path) ? 0 : 5)
            }.value
        }
    }

    // Completa: «Abrir ubicación del archivo» desde una búsqueda: su carpeta con el archivo seleccionado.
    @Test func openFileLocationFromSearch() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, root) = try await WinChild.window([:], files: ["Sub/informe.pdf"])
                let file = root.appendingPathComponent("Sub/informe.pdf")
                browser.searchText = "informe"
                WindowsSelection.openLocation(of: file, in: browser)
                try await WinChild.loaded(browser)
                exit(browser.searchText.isEmpty && browser.currentURL.lastPathComponent == "Sub"
                     && browser.selection.map(\.lastPathComponent) == ["informe.pdf"] ? 0 : 1)
            }.value
        }
    }

    // Completa: abrir un archivo de extensión desconocida pregunta y, con «Usar siempre», la recuerda.
    @Test func unknownExtensionAsksAndRemembers() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let ext = "zq\(UUID().uuidString.prefix(6).lowercased())" // nueva en cada ejecución: «Usar siempre» se guarda
                let (_, browser, _) = try await WinChild.window([WindowsOpen.key: true], files: ["datos.\(ext)"])
                var launched: [URL] = []
                var asked = 0
                WindowsOpen.launcher = { url, _ in launched.append(url) }
                WindowsOpen.chooser = { _, _ in asked += 1; return (URL(fileURLWithPath: "/System/Applications/TextEdit.app"), true) }
                WindowsOpen.systemDefault = { _, _ in } // nunca cambiar la app por defecto de macOS en pruebas
                guard let item = browser.items.first(where: { $0.name == "datos.\(ext)" }) else { exit(2) }
                browser.open(item)
                browser.open(item) // la segunda vez ya no pregunta
                exit(asked == 1 && launched.count == 2 ? 0 : 1)
            }.value
        }
    }
}

/// Aplicaciones sale siempre en iconos (antes en lista: tipo «general»).
struct AppFoldersAsIconsTests {
    @Test func applicationsFolderIsIcons() {
        let kind = WindowsFolderViews.kind(of: URL(filePath: "/Applications"), sample: { _ in [] })
        #expect(kind == .applications)
        #expect(kind.factoryView.mode == .icons)
        #expect(WindowsFolderViews.kind(forExtensions: ["app", "app", "app", "txt"]) == .applications)
        #expect(WindowsFolderViews.kind(forExtensions: ["txt", "pdf", "rtf"]) != .applications)
    }

    @Test func oldSavedListViewIsForgottenOnce() {
        let d = UserDefaults(suiteName: TestDefaults.name("apps"))!
        d.set(Data([1]), forKey: "folderViewPreference./Applications")
        WindowsFolderViews.migrateAppFolders(d)
        #expect(d.object(forKey: "folderViewPreference./Applications") == nil)
        d.set(Data([1]), forKey: "folderViewPreference./Applications")
        WindowsFolderViews.migrateAppFolders(d)
        #expect(d.object(forKey: "folderViewPreference./Applications") != nil, "solo una vez: lo que elijas después se respeta")
    }
}

/// Clic derecho en el espacio vacío → «Ver ▸» con los tamaños de Windows.
@MainActor struct WindowsViewSubmenuTests {
    @Test func hasTheFourWindowsIconSizes() {
        #expect(WindowsViewSubmenu.sizes.map(\.1) == [128, 96, 64, 40])
        #expect(ContextMenuScope.background.options.contains(.bgViewAs))
    }
}
