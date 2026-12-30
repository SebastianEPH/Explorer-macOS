import AppKit
import Foundation
import Testing
@testable import NuFinder

/// «Extraer aquí» cuando la carpeta ya existe, y que al terminar quede seleccionada.
@Suite(.serialized) @MainActor
struct ArchiveConflictTests {
    private let fm = FileManager.default

    @Test func planAsksOnlyWhenTheFolderExists() throws {
        let dir = fm.temporaryDirectory.appendingPathComponent("Conflicto-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        for name in ["a", "b"] { try fm.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true) }
        try Data().write(to: dir.appendingPathComponent("d")) // un archivo con ese nombre no se pisa
        let zips = ["a.zip", "a.tar", "b.zip", "c.zip", "d.zip"].map { dir.appendingPathComponent($0) }
        var asked: [String] = []
        func plan(_ mode: ArchiveConflict.Mode, _ answer: ArchiveConflict.Choice = .replace, all: Bool = false) -> [String?] {
            asked = []
            return ArchiveConflict.plan(zips, in: dir, mode: mode) { url, _ in asked.append(url.lastPathComponent); return (answer, all) }.map { $0.existing?.lastPathComponent }
        }
        #expect(plan(.ask) == ["a", nil, "b", nil, nil] && asked == ["a", "b"])
        #expect(plan(.ask, all: true) == ["a", nil, "b", nil, nil] && asked == ["a"])
        #expect(plan(.ask, .skip).count == 3)
        #expect(plan(.ask, .keepBoth) == [nil, nil, nil, nil, nil])
        #expect(plan(.replace) == ["a", nil, "b", nil, nil] && asked.isEmpty)
        #expect(plan(.keepBoth) == [nil, nil, nil, nil, nil] && asked.isEmpty)
        let defaults = UserDefaults(suiteName: TestDefaults.name("Conflicto"))!
        defaults.set("", forKey: ArchiveConflict.key)
        #expect(ArchiveConflict.mode(defaults) == .keepBoth)
        #expect(DefaultSettings.mine[ArchiveConflict.key] as? String == "ask")
    }

    // Flujo: extraer → queda seleccionada → extraer otra vez → pregunta → sobrescribir / conservar / cancelar / zip dañado.
    @Test(arguments: [true, false]) func extractingTwice(progress: Bool) async throws {
        UserDefaults.standard.set(progress, forKey: ArchiveJob.key)
        UserDefaults.standard.set("ask", forKey: ArchiveConflict.key)
        let original = ArchiveConflict.ask
        defer {
            ArchiveConflict.ask = original
            UserDefaults.standard.removeObject(forKey: ArchiveJob.key); UserDefaults.standard.removeObject(forKey: ArchiveConflict.key)
        }
        let root = fm.temporaryDirectory.appendingPathComponent("Conflicto-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("ver", isDirectory: true), file = root.appendingPathComponent("nota.txt")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("del zip".utf8).write(to: file)
        try ArchiveService.createZip(from: [file], at: dir.appendingPathComponent("Fotos.zip"))

        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: dir)
        let window = try #require(try await TestWindows.window(at: dir, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        func names() throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: dir.path).filter { $0 != ".DS_Store" }) }
        func extract() async throws {
            for _ in 0..<60 where !browser.items.contains(where: { $0.name == "Fotos.zip" }) { try await Task.sleep(for: .milliseconds(50)) }
            browser.selection = [try #require(browser.items.first { $0.name == "Fotos.zip" }).url]
            browser.extractSelectedArchives()
            for _ in 0..<200 where !browser.archiveJobs.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(900))
            #expect(browser.detailTitle == nil)
        }
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        func selected() -> [String] { browser.items.filter { browser.selection.contains($0.url) }.map(\.name) }
        var asked = 0, answer = ArchiveConflict.Choice.replace
        ArchiveConflict.ask = { _, _ in asked += 1; return (answer, false) }

        try await extract()
        #expect(asked == 0 && selected() == ["Fotos"], "la carpeta extraída queda seleccionada")

        let folder = dir.appendingPathComponent("Fotos"), note = folder.appendingPathComponent("nota.txt")
        try Data("cambiada".utf8).write(to: note)
        try Data("mío".utf8).write(to: folder.appendingPathComponent("mio.txt"))
        answer = .skip; try await extract()
        #expect(asked == 1 && text(note) == "cambiada")

        answer = .replace; try await extract()
        #expect(asked == 2 && text(note) == "del zip")
        #expect(fm.fileExists(atPath: folder.appendingPathComponent("mio.txt").path), "lo demás de la carpeta se queda")
        #expect(try names() == ["Fotos", "Fotos.zip"], "ni copias ni restos")
        #expect(selected() == ["Fotos"])

        answer = .keepBoth; try await extract()
        #expect(try names().count == 3)
        #expect(selected().count == 1 && selected() != ["Fotos"], "queda seleccionada la nueva")

        // Dañado y «Sobrescribir»: lo que había sigue entero.
        try Data("no es un zip".utf8).write(to: dir.appendingPathComponent("Fotos.zip"))
        answer = .replace; try await extract()
        #expect(browser.errorMessage != nil && text(note) == "del zip")
        #expect(try names().count == 3)
        browser.errorMessage = nil
    }
}
