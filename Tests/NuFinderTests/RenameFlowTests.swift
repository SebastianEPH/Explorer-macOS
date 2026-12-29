import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Renombrar de punta a punta con una ventana real: aparece el campo, tiene el foco,
/// se escribe y al pulsar Intro el archivo cambia de nombre en el disco.
@Suite(.serialized) @MainActor
struct RenameFlowTests {
    private func spin(_ s: Double = 0.5) async throws {
        _ = NSApplication.shared
        try await Task.sleep(for: .milliseconds(Int(s * 1000)))
    }

    private func folder(_ files: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenameFlow-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for f in files { try Data("x".utf8).write(to: url.appendingPathComponent(f)) }
        return url.standardizedFileURL
    }

    private func open(_ url: URL) async throws -> (NSWindow, BrowserModel) {
        let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        WindowService.open(at: url)
        try await spin()
        let window = try #require(try await TestWindows.window(at: url, excluding: before))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<30 where browser.isLoading || browser.items.isEmpty { try await spin(0.1) }
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return (window, browser)
    }

    /// El campo de texto que está editando (el editor de campo es el primer respondedor).
    private func editingField(in window: NSWindow) -> NSTextField? {
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSTextField { return field }
        return nil
    }

    /// Simula al usuario: escribe el nombre en el campo con foco y pulsa Intro.
    private func type(_ text: String, in window: NSWindow) async throws -> Bool {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try await spin(0.4)
        return true
    }

    private func flow(viewMode: FileViewMode, stealFocus: Bool = false, start: (BrowserModel, URL) -> Void) async throws {
        let dir = try folder(["viejo.txt", "otro.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = viewMode
        try await spin(0.4)
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let file = try #require(browser.items.first { $0.name == "viejo.txt" }?.url)
        start(browser, file)
        if stealFocus {
            // Lo que hace macOS al cerrarse el menú contextual: devuelve el foco a la lista.
            for _ in 0..<100 where editingField(in: window) == nil { try await spin(0.02) }
            window.makeFirstResponder(nil)
        }
        try await spin(0.6)
        window.makeKeyAndOrderFront(nil) // otras pruebas en paralelo abren ventanas que se quedan delante
        try await spin(0.2)
        #expect(browser.renameTarget == file, "el renombrado se canceló solo (\(viewMode)) \(String(describing: browser.renameTarget)) vs \(file)")
        #expect(editingField(in: window)?.stringValue == "viejo.txt", "el campo de renombrar no tiene el foco (\(viewMode))")
        #expect(try await type("nuevo.txt", in: window), "no se pudo escribir en el campo (\(viewMode))")
        let moved = FileManager.default.fileExists(atPath: dir.appendingPathComponent("nuevo.txt").path)
        #expect(moved, "el archivo no cambió de nombre (\(viewMode))")
        #expect(browser.renameTarget == nil)
    }

    @Test func renameFromContextMenuInList() async throws {
        try await flow(viewMode: .list) { b, f in b.selection = [f]; b.renameTarget = f }
    }

    @Test func renameFromContextMenuInIcons() async throws {
        try await flow(viewMode: .icons) { b, f in b.selection = [f]; b.renameTarget = f }
    }

    @Test func renameFromContextMenuInCompact() async throws {
        try await flow(viewMode: .compact) { b, f in b.selection = [f]; b.renameTarget = f }
    }

    /// Clic derecho sobre un archivo NO seleccionado → Renombrar: cambia la selección y a la vez
    /// pide el renombrado (lo que hace el menú contextual).
    @Test func renameWhenSelectionChangesAtTheSameTime() async throws {
        try await flow(viewMode: .list) { b, f in
            b.selection = Set(b.items.filter { $0.name == "otro.txt" }.map(\.url))
            b.selection = [f]; b.renameTarget = f
        }
    }

    /// Al cerrarse el menú contextual el foco vuelve a la lista justo cuando aparece el campo:
    /// antes eso terminaba la edición sin cambios y el renombrado se cancelaba solo.
    @Test func renameSurvivesFocusReturningAfterTheMenuCloses() async throws {
        try await flow(viewMode: .list, stealFocus: true) { b, f in b.selection = [f]; b.renameTarget = f }
    }

    @Test func renameSurvivesFocusReturningInIcons() async throws {
        try await flow(viewMode: .icons, stealFocus: true) { b, f in b.selection = [f]; b.renameTarget = f }
    }

    /// Pasado el primer momento, hacer clic fuera no le roba el foco a lo demás (como el original).
    @Test func focusLostLaterIsNotStolenBack() async throws {
        UserDefaults.standard.set(false, forKey: RenameGuard.keepFocusKey)
        defer { UserDefaults.standard.removeObject(forKey: RenameGuard.keepFocusKey) }
        let dir = try folder(["a.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = .list
        try await spin(0.4)
        let file = try #require(browser.items.first?.url)
        browser.selection = [file]; browser.renameTarget = file
        try await spin(RenameGuard.grace + 0.3)
        window.makeKeyAndOrderFront(nil)
        try await spin(0.2)
        #expect(editingField(in: window) != nil)
        window.makeFirstResponder(nil)
        try await spin(0.4)
        #expect(editingField(in: window) == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// Bug: se escribía la primera letra («E»), algo le quitaba el foco al campo (recarga de la
    /// carpeta, tamaños, menú que se cierra) y macOS lo tomaba como «terminar»: renombraba a «E».
    /// Perder el foco sin pulsar Intro ni hacer clic no debe renombrar a medias.
    @Test func losingFocusWhileTypingDoesNotRenameHalfway() async throws {
        let dir = try folder(["viejo.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = .list
        try await spin(0.4)
        let file = try #require(browser.items.first?.url)
        browser.selection = [file]; browser.renameTarget = file
        try await spin(0.6)
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { Issue.record("sin foco"); return }
        editor.selectAll(nil)
        editor.insertText("E", replacementRange: editor.selectedRange())
        window.makeFirstResponder(nil)
        browser.reload()
        try await spin(0.6)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("E").path), "renombró a medias")
        #expect(browser.renameTarget == file, "el renombrado se cerró solo")
        #expect(editingField(in: window) != nil, "el campo no recuperó el foco")
        #expect(try await type("Explorer.txt", in: window))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Explorer.txt").path))
        for _ in 0..<20 where !browser.items.contains(where: { $0.name == "Explorer.txt" }) { try await spin(0.1) }
        #expect(browser.items.map(\.name) == ["Explorer.txt"], "la lista sigue con el nombre anterior")
    }

    /// Pulsa teclas de verdad: el evento entra por la ventana como desde el teclado
    /// (las demás pruebas escribían directamente en el campo y no veían quién se quedaba las teclas).
    private func press(_ text: String, in window: NSWindow) async throws {
        for ch in text {
            let s = String(ch)
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let code: UInt16 = s == "\r" ? 36 : 0
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s,
                                            isARepeat: false, keyCode: code) { window.sendEvent(e) }
            }
            try await spin(0.05)
        }
    }

    /// Bug real: escribir «a» en el campo seleccionaba el primer archivo que empieza por «a»
    /// (la búsqueda por teclado de la lista se quedaba las letras) y el nombre no cambiaba.
    @Test(arguments: [FileViewMode.list, .icons, .compact])
    func typingWithTheKeyboardGoesToTheField(mode: FileViewMode) async throws {
        // Aquí se prueba que las teclas llegan al campo, con un nombre que cambia de extensión.
        UserDefaults.standard.set(false, forKey: WindowsExplorer.extensionWarningKey)
        defer { UserDefaults.standard.removeObject(forKey: WindowsExplorer.extensionWarningKey) }
        let dir = try folder(["viejo.txt", "abc.txt", "explorer-otro.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = mode
        try await spin(0.4)
        let file = try #require(browser.items.first { $0.name == "viejo.txt" }?.url)
        browser.selection = [file]; browser.renameTarget = file
        try await spin(0.6)
        window.makeKeyAndOrderFront(nil)
        try await spin(0.2)
        let editor = try #require(window.firstResponder as? NSTextView, "el campo no tiene el foco (\(mode))")
        editor.selectAll(nil)
        try await press("a Explorer", in: window)
        #expect(browser.selection == [file], "escribir cambió la selección a otro archivo (\(mode))")
        #expect(editingField(in: window)?.stringValue == "a Explorer", "las letras no llegaron al campo (\(mode))")
        try await press("\r", in: window)
        try await spin(0.4)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a Explorer").path), "no se renombró (\(mode))")
        #expect(browser.renameTarget == nil)
    }

    /// Esc cancela sin tocar el archivo.
    @Test func escapeCancels() async throws {
        let dir = try folder(["a.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = .list
        try await spin(0.4)
        let file = try #require(browser.items.first?.url)
        browser.selection = [file]; browser.renameTarget = file
        try await spin(0.8)
        guard let editor = window.firstResponder as? NSTextView else { Issue.record("el campo no tiene el foco"); return }
        editor.insertText("zzz", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        try await spin(0.3)
        #expect(browser.renameTarget == nil)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.txt").path))
    }
}

/// Unitarias: lo que hace `rename` y la regla para recuperar el foco.
@Suite @MainActor
struct RenameLogicTests {
    private func setup(_ files: [String]) throws -> (URL, BrowserModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RenameLogic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for f in files { try Data("x".utf8).write(to: root.appendingPathComponent(f)) }
        return (root, BrowserModel(initialURL: root, restoresSession: false))
    }

    @Test func renamesAFile() throws {
        let (root, b) = try setup(["a.txt"])
        let a = root.appendingPathComponent("a.txt")
        b.renameTarget = a
        b.rename(a, to: "  b.txt  ")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("b.txt").path))
        #expect(b.renameTarget == nil && b.errorMessage == nil)
    }

    @Test func sameNameJustCloses() throws {
        let (root, b) = try setup(["a.txt"])
        let a = root.appendingPathComponent("a.txt")
        b.renameTarget = a
        b.rename(a, to: "a.txt")
        #expect(b.renameTarget == nil && b.errorMessage == nil)
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func slashOrEmptyIsRejectedAndKeepsEditing() throws {
        let (root, b) = try setup(["a.txt"])
        let a = root.appendingPathComponent("a.txt")
        for bad in ["x/y", "   "] {
            b.renameTarget = a; b.errorMessage = nil
            b.rename(a, to: bad)
            #expect(b.errorMessage != nil)
            #expect(b.renameTarget == a)
        }
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func existingNameIsRejected() throws {
        let (root, b) = try setup(["a.txt", "b.txt"])
        let a = root.appendingPathComponent("a.txt")
        b.renameTarget = a
        b.rename(a, to: "b.txt")
        #expect(b.errorMessage != nil)
        #expect(FileManager.default.fileExists(atPath: a.path))
    }

    @Test func keepFocusRules() {
        #expect(RenameGuard.onFocusLost(stillRenaming: true, byClick: false, nameChanged: true) == .refocus)
        #expect(RenameGuard.onFocusLost(stillRenaming: true, byClick: false, nameChanged: false) == .refocus)
        #expect(RenameGuard.onFocusLost(stillRenaming: true, byClick: true, nameChanged: true) == .commit)
        #expect(RenameGuard.onFocusLost(stillRenaming: true, byClick: true, nameChanged: false) == .cancel)
        #expect(RenameGuard.onFocusLost(stillRenaming: false, byClick: false, nameChanged: true) == .none)
        #expect(!RenameGuard.lostByClick(nil))
    }

    @Test func refocusOnlyAtTheStartAndWithoutTyping() {
        let start = Date()
        #expect(RenameGuard.shouldRefocus(focused: false, appearedAt: start, now: start.addingTimeInterval(0.1), nameChanged: false, stillRenaming: true))
        #expect(!RenameGuard.shouldRefocus(focused: true, appearedAt: start, now: start, nameChanged: false, stillRenaming: true))
        #expect(!RenameGuard.shouldRefocus(focused: false, appearedAt: start, now: start.addingTimeInterval(RenameGuard.grace + 0.1), nameChanged: false, stillRenaming: true))
        #expect(!RenameGuard.shouldRefocus(focused: false, appearedAt: start, now: start, nameChanged: true, stillRenaming: true))
        #expect(!RenameGuard.shouldRefocus(focused: false, appearedAt: start, now: start, nameChanged: false, stillRenaming: false))
    }

}

extension RenameFlowTests {
    /// Como Windows: al empezar a renombrar queda seleccionado el nombre sin «.txt» (con el menú o con foco robado).
    @Test(arguments: [(FileViewMode.list, false), (.icons, false), (.list, true)])
    func selectsNameWithoutExtension(viewMode: FileViewMode, stealFocus: Bool) async throws {
        UserDefaults.standard.register(defaults: [WindowsExplorer.renameStemKey: true])
        let dir = try folder(["informe final.txt"])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = viewMode
        try await spin(0.4)
        window.makeKeyAndOrderFront(nil)
        let file = try #require(browser.items.first?.url)
        browser.selection = [file]; browser.renameTarget = file
        if stealFocus {
            for _ in 0..<100 where editingField(in: window) == nil { try await spin(0.02) }
            window.makeFirstResponder(nil)
        }
        try await spin(0.9)
        window.makeKeyAndOrderFront(nil)
        try await spin(0.2)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.string == "informe final.txt")
        #expect(editor.selectedRange() == NSRange(location: 0, length: 13), "seleccionado: \(editor.selectedRange()) (\(viewMode), robado: \(stealFocus))")
        browser.renameTarget = nil
    }

    /// En iconos con un nombre largo se veía «8e18d045-40» y nada más: ahora el campo usa varias líneas,
    /// se ve el nombre entero, queda seleccionado sin la extensión y se puede renombrar con Intro.
    @Test func longNameInIconsIsFullyVisibleAndRenames() async throws {
        UserDefaults.standard.register(defaults: [WindowsExplorer.renameStemKey: true, RenameBox.key: true])
        let long = "8e18d045-40a1-4c2b-9f3e-77aa01bb22cc.mp4"
        let dir = try folder([long])
        let (window, browser) = try await open(dir)
        defer { window.close() }
        browser.viewMode = .icons
        try await spin(0.4)
        window.makeKeyAndOrderFront(nil)
        let file = try #require(browser.items.first?.url)
        browser.selection = [file]; browser.renameTarget = file
        try await spin(0.9)
        window.makeKeyAndOrderFront(nil)
        try await spin(0.2)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.string == long)
        #expect(editor.selectedRange() == NSRange(location: 0, length: long.count - 4))
        let lineHeight = editor.font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? 14
        #expect(editor.frame.height > lineHeight * 1.5, "el nombre largo tiene que verse en varias líneas: alto \(editor.frame.height)")
        editor.insertText("nuevo", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        try await spin(0.4)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("nuevo.mp4").path))
    }
}
