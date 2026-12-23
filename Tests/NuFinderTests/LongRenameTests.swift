import AppKit
import Testing
@testable import NuFinder

/// Renombrar un nombre largo en la lista: el campo debe caber en la columna Nombre (y desplazarse dentro),
/// no salirse por la derecha recortado, donde el cursor desaparece.
@Suite(.serialized) @MainActor
struct LongRenameTests {
    private func spin(_ s: Double) async throws { _ = NSApplication.shared; try await Task.sleep(for: .milliseconds(Int(s * 1000))) }

    @Test func longNameFieldFitsTheNameColumn() async throws {
        UserDefaults.standard.set(false, forKey: RenameWiden.key) // apagado: el campo queda dentro de la columna
        defer { UserDefaults.standard.removeObject(forKey: RenameWiden.key) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LongRename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let long = "[SPSX]-Crash.Team.Racing.Nitro.Fueled-CUSA13795-v1.21-muy-muy-largo-para-que-no-quepa-en-la-columna.pkg"
        try Data("x".utf8).write(to: dir.appendingPathComponent(long))
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: dir)
        try await spin(0.5)
        let window = try #require(try await TestWindows.window(at: dir, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<30 where browser.items.isEmpty { try await spin(0.1) }
        browser.viewMode = .list
        try await spin(0.4)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        let url = try #require(browser.items.first?.url)
        browser.selection = [url]
        browser.renameTarget = url
        var field: NSTextField?
        for _ in 0..<20 {
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, let f = editor.delegate as? NSTextField { field = f; break }
            try await spin(0.1)
        }
        let f = try #require(field, "no apareció el campo")
        var view: NSView? = f
        var table: NSTableView?
        while let v = view { if let t = v as? NSTableView { table = t; break }; view = v.superview }
        let t = try #require(table)
        let nameColumn = t.rect(ofColumn: 0)
        let fieldRect = t.convert(f.bounds, from: f)
        #expect(fieldRect.maxX <= nameColumn.maxX + 1, "el campo (\(fieldRect.maxX)) se sale de la columna Nombre (\(nameColumn.maxX))")
        // El campo tiene que desplazarse con el cursor (si no, al ir a la derecha el final no se ve).
        try await spin(0.4)
        #expect(f.cell?.isScrollable == true, "el campo no se desplaza")
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.moveToEndOfLine(nil)
        editor.scrollRangeToVisible(editor.selectedRange())
        try await spin(0.2)
        let caret = editor.layoutManager!.boundingRect(forGlyphRange: NSRange(location: max(0, (editor.string as NSString).length - 1), length: 1), in: editor.textContainer!)
        #expect(editor.visibleRect.intersects(caret), "el final del nombre no se ve con el cursor al final")
        browser.renameTarget = nil
    }

    /// Flujo: renombrar un nombre largo → el recuadro crece por encima de Tipo/Tamaño (la columna Nombre
    /// no cambia de ancho) → al terminar todo queda igual.
    @Test func renameBoxGrowsOverOtherColumns() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.set(true, forKey: RenameWiden.key)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Widen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("[SPSX]-Crash.Team.Racing.Nitro.Fueled-CUSA13795-largo.pkg"))
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: dir)
        try await spin(0.5)
        let window = try #require(try await TestWindows.window(at: dir, excluding: before))
        defer { window.close() }
        window.setContentSize(NSSize(width: 1100, height: 600))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<30 where browser.items.isEmpty { try await spin(0.1) }
        browser.viewMode = .list
        try await spin(0.4)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        func all(_ v: NSView) -> [NSTableView] { ((v as? NSTableView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        let t = try #require(all(window.contentView!).first { $0.tableColumns.count > 1 })
        let name = try #require(t.tableColumns.first)
        name.width = 240
        try await spin(0.2)
        let url = try #require(browser.items.first?.url)
        browser.selection = [url]
        browser.renameTarget = url
        try await spin(0.6)
        let editor = try #require(window.firstResponder as? NSTextView)
        let field = try #require(editor.delegate as? NSTextField)
        let fieldRect = t.convert(field.bounds, from: field)
        #expect(abs(name.width - 240) < 2, "la columna Nombre no debe cambiar (\(name.width))")
        #expect(fieldRect.maxX > t.rect(ofColumn: 0).maxX + 50, "el recuadro no pasa por encima de la columna Tipo (\(fieldRect))")
        // Clic en la parte del recuadro que queda encima de «Tipo»: el cursor va ahí y se sigue renombrando.
        let point = NSPoint(x: t.rect(ofColumn: 0).maxX + 30, y: fieldRect.midY)
        let inWindow = t.convert(point, to: nil)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let original = RenameWiden.forward
        defer { RenameWiden.forward = original }
        RenameWiden.forward = { editor, event in // como haría el campo: cursor donde se pulsó
            let local = editor.convert(event.locationInWindow, from: nil)
            editor.setSelectedRange(NSRange(location: editor.characterIndexForInsertion(at: local), length: 0))
        }
        #expect(RenameWiden.handle(down) == nil, "el clic sobre la parte del recuadro encima de Tipo no llegó al texto")
        try await spin(0.3)
        #expect(browser.renameTarget == url, "el clic terminó el renombrado")
        #expect(editor.selectedRange().location > 10, "el cursor no fue a donde se hizo clic (\(editor.selectedRange()))")
        // Un clic lejos del recuadro sigue su camino (termina el renombrado como siempre).
        let far = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: t.convert(NSPoint(x: 5, y: fieldRect.maxY + 200), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
        #expect(RenameWiden.handle(far) != nil)
        browser.renameTarget = nil
        try await spin(0.4)
        #expect(abs(name.width - 240) < 2)
    }

    @Test func clickNearTheBoxCounts() {
        let box = NSRect(x: 100, y: 100, width: 300, height: 20)
        #expect(RenameWiden.clickHitsBox(NSPoint(x: 398, y: 118), box: box))
        #expect(RenameWiden.clickHitsBox(NSPoint(x: 403, y: 123), box: box), "el borde también cuenta")
        #expect(!RenameWiden.clickHitsBox(NSPoint(x: 420, y: 110), box: box))
    }
}

struct KindColumnTests {
    @Test func extensionFirst() {
        #expect(KindColumn.text(name: "juego.PKG", kind: "Paquete de instalador plano", isDirectory: false, mode: "both") == "pkg · Paquete de instalador plano")
        #expect(KindColumn.text(name: "juego.pkg", kind: "Paquete", isDirectory: false, mode: "extension") == "pkg")
        #expect(KindColumn.text(name: "juego.pkg", kind: "Paquete", isDirectory: false, mode: nil) == "Paquete", "sin tocar = original")
        #expect(KindColumn.text(name: "Mis.Fotos", kind: "Carpeta", isDirectory: true, mode: "both") == "Carpeta")
        #expect(KindColumn.text(name: "LEEME", kind: "Documento", isDirectory: false, mode: "both") == "Documento")
        #expect(DefaultSettings.mine[KindColumn.key] as? String == "extension")
        #expect(KindColumn.width(mode: "extension").ideal < KindColumn.width(mode: nil).ideal)
        #expect(KindColumn.width(mode: nil).min == 90 && KindColumn.width(mode: nil).ideal == 130 && KindColumn.width(mode: nil).max == nil, "original")
    }
}

struct PathAlignmentTests {
    @Test func leftWhenItFitsRightWhenItDoesNot() {
        #expect(TrailingPathLayout.startsAtLeft(total: 300, available: 800))
        #expect(!TrailingPathLayout.startsAtLeft(total: 900, available: 800))
    }
}

/// Clic fuera del recuadro de renombrar: termina (guarda si cambió, cierra si no).
extension LongRenameTests {
    @Test func outsideClickRules() {
        #expect(RenameOutsideClick.shouldRename(text: "nuevo.txt", original: "viejo.txt"))
        #expect(!RenameOutsideClick.shouldRename(text: "viejo.txt", original: "viejo.txt"))
        #expect(!RenameOutsideClick.shouldRename(text: "  ", original: "viejo.txt"))
        #expect(!RenameOutsideClick.shouldRename(text: nil, original: "viejo.txt"))
    }

    func renameThenClickOutside(type text: String?) async throws -> (URL, BrowserModel) {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OutsideClick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("viejo.txt"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("otro.txt"))
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: dir)
        try await spin(0.5)
        let window = try #require(try await TestWindows.window(at: dir, excluding: before))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<30 where browser.items.isEmpty { try await spin(0.1) }
        browser.viewMode = .list
        try await spin(0.4)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        let url = try #require(browser.items.first { $0.name == "viejo.txt" }?.url)
        browser.selection = [url]
        browser.renameTarget = url
        var editor: NSTextView?
        for _ in 0..<20 { if let e = window.firstResponder as? NSTextView, e.isFieldEditor { editor = e; break }; try await spin(0.1) }
        let e = try #require(editor, "no apareció el campo")
        if let text { e.selectAll(nil); e.insertText(text, replacementRange: e.selectedRange()) }
        // Clic abajo en la lista, lejos del recuadro
        let far = NSPoint(x: window.frame.width / 2, y: 30)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: far, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        RenameOutsideClick.handle(click)
        try await spin(0.6)
        window.close()
        return (dir, browser)
    }

    @Test func clickOutsideSavesTheNewName() async throws {
        let (dir, browser) = try await renameThenClickOutside(type: "nuevo.txt")
        #expect(browser.renameTarget == nil, "sigue renombrando")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("nuevo.txt").path), "no se guardó el nombre")
    }

    @Test func clickOutsideWithoutChangesJustCloses() async throws {
        let (dir, browser) = try await renameThenClickOutside(type: nil)
        #expect(browser.renameTarget == nil)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("viejo.txt").path))
    }
}
