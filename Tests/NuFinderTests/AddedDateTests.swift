import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Lo recién llegado a una carpeta sale primero aunque el archivo conserve fechas antiguas.
@Suite(.serialized) @MainActor
struct AddedDateTests {
    private func defaults(mix: Bool) -> UserDefaults {
        let d = UserDefaults(suiteName: TestDefaults.name("AddedDate"))!
        d.set(mix, forKey: AddedDate.mixKey)
        return d
    }

    private func add(_ name: String, to root: URL, folder: Bool = false, daysOld: Double) throws {
        let url = root.appendingPathComponent(name)
        if folder { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) } else { try Data(count: 1).write(to: url) }
        let date = Date().addingTimeInterval(-daysOld * 86_400)
        try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
    }

    /// Entran en este orden: viejo, carpeta, medio.
    private func makeFolder() async throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Added-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try add("viejo.txt", to: root, daysOld: 10)
        try await Task.sleep(for: .milliseconds(1100))
        try add("carpeta", to: root, folder: true, daysOld: 1)
        try await Task.sleep(for: .milliseconds(1100))
        try add("medio.txt", to: root, daysOld: 5)
        return root
    }

    private func wait(_ browser: BrowserModel, count: Int) async throws {
        for _ in 0..<250 where browser.items.count != count { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func settingsAndDirection() {
        #expect(UserDefaults(suiteName: TestDefaults.name("AddedDateEmpty"))!.object(forKey: AddedDate.mixKey) == nil)
        #expect(DefaultSettings.mine[AddedDate.mixKey] as? Bool == true)
        #expect(!AddedDate.ascending(true, choosing: .added, from: .name), "se empieza por lo más nuevo")
        #expect(AddedDate.ascending(true, choosing: .added, from: .added), "otro clic lo invierte")
        #expect(AddedDate.ascending(false, choosing: .name, from: .added))
        #expect(!AddedDate.ascending(false, choosing: .size, from: .modified), "los demás órdenes, como siempre")
        #expect(AddedDate.showsColumn(always: false, [SortCriterion(field: .added, ascending: false)]))
        #expect(!AddedDate.showsColumn(always: false, [SortCriterion(field: .modified, ascending: false)]))
    }

    // Flujo: clic en la columna → llega un archivo con fecha de hace un año → sale el primero.
    @Test func aNewDownloadWithOldDatesGoesFirst() async throws {
        let root = try await makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let browser = BrowserModel(initialURL: root, restoresSession: false, defaults: defaults(mix: true))
        try await wait(browser, count: 3)
        browser.columnSortOrder.wrappedValue = [ColumnSortComparator(field: .added)]
        #expect(browser.items.map(\.name) == ["medio.txt", "carpeta", "viejo.txt"])

        try await Task.sleep(for: .milliseconds(1100))
        try add("descarga.jpg", to: root, daysOld: 365)
        try await wait(browser, count: 4) // lo detecta la app, sin recargar a mano
        #expect(browser.items.first?.name == "descarga.jpg")

        // Lo que pasaba: por fecha de modificación queda al final, no arriba.
        browser.columnSortOrder.wrappedValue = [ColumnSortComparator(field: .modified, order: .reverse)]
        #expect(browser.items.map(\.name) == ["carpeta", "medio.txt", "viejo.txt", "descarga.jpg"])
    }

    @Test func offKeepsFoldersOnTop() async throws {
        let root = try await makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let browser = BrowserModel(initialURL: root, restoresSession: false, defaults: defaults(mix: false))
        try await wait(browser, count: 3)
        browser.columnSortOrder.wrappedValue = [ColumnSortComparator(field: .added)]
        #expect(browser.items.map(\.name) == ["carpeta", "medio.txt", "viejo.txt"])
    }

    @Test func downloadsMovesToAddedOnlyOnce() throws {
        let d = UserDefaults(suiteName: TestDefaults.name("AddedDateMigrate"))!
        let home = URL(fileURLWithPath: "/Users/prueba")
        let key = "folderViewPreference./Users/prueba/Downloads"
        func save(_ field: String) throws {
            d.set(try JSONEncoder().encode(FolderViewPreference(viewMode: "List", showsKind: true, showsSize: false, showsModified: true,
                                                                sortFields: [field], sortAscending: [true])), forKey: key)
        }
        func saved() throws -> FolderViewPreference { try JSONDecoder().decode(FolderViewPreference.self, from: d.data(forKey: key)!) }
        d.removeObject(forKey: AddedDate.migratedKey)
        try save("Kind")
        AddedDate.migrate(d, home: home)
        #expect(try saved().sortFields == ["Date Added"])
        #expect(try saved().sortAscending == [false])
        #expect(try saved().showsSize == false, "lo demás no cambia")
        try save("Name")
        AddedDate.migrate(d, home: home)
        #expect(try saved().sortFields == ["Name"], "lo que se elija después se respeta")
    }

    // La app de verdad: la columna aparece en la tabla al ordenar por ella.
    @Test func columnAppearsInTheWindow() async throws {
        let root = try await makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        browser.viewMode = .list
        try await wait(browser, count: 3)
        func titles() -> [String] {
            SidebarClicker.views(NSTableView.self, in: window.contentView!).flatMap { $0.tableColumns.map(\.title) }
        }
        let names = ["Date Added", "Fecha en que se añadió"]
        browser.columnSortOrder.wrappedValue = [ColumnSortComparator(field: .name)]
        try await Task.sleep(for: .milliseconds(800))
        if !UserDefaults.standard.bool(forKey: AddedDate.columnKey) { #expect(!titles().contains(where: names.contains)) }
        browser.columnSortOrder.wrappedValue = [ColumnSortComparator(field: .added)]
        for _ in 0..<40 where !titles().contains(where: names.contains) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(titles().contains(where: names.contains), "\(titles())")
    }
}
