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
        browser.renameTarget = nil
        try await spin(0.4)
        #expect(abs(name.width - 240) < 2)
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
