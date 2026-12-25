import Foundation
import Testing
@testable import NuFinder

/// Fallos encontrados en la revisión de diciembre de 2026, cada uno con su prueba.
@MainActor
@Suite(.serialized)
struct EdgeCaseTests {
    private let fm = FileManager.default

    private func temp() throws -> URL {
        let url = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Borde-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func model(_ url: URL) -> BrowserModel {
        BrowserModel(initialURL: url, restoresSession: false, defaults: UserDefaults(suiteName: TestDefaults.name("borde"))!)
    }
    private func wait(_ seconds: Double = 5, _ condition: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 20) where !condition() { try await Task.sleep(for: .milliseconds(50)) }
    }
    private func run(_ path: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments; process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
    }
    private func manyFiles(_ count: Int, in folder: URL) throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<count { fm.createFile(atPath: folder.appendingPathComponent("un-nombre-bastante-largo-para-llenar-la-salida-\(i).txt").path, contents: nil) }
    }
    private final class Flag: @unchecked Sendable { var done = false }

    // MARK: Programas con mucha salida (se quedaban colgados para siempre)

    @Test func extractingAZipWithThousandsOfFilesFinishes() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        try manyFiles(2500, in: root.appendingPathComponent("muchos"))
        let zip = root.appendingPathComponent("muchos.zip"), out = root.appendingPathComponent("fuera")
        try run("/usr/bin/zip", ["-r", "-q", zip.path, "muchos"], in: root)
        let flag = Flag()
        Thread.detachNewThread { try? ArchiveService.extract(zip, to: out); flag.done = true }
        try await wait(15) { flag.done }
        #expect(flag.done, "extraer se quedó colgado")
        #expect((try? fm.contentsOfDirectory(atPath: out.appendingPathComponent("muchos").path).count) == 2500)
    }

    @Test func gitStatusOfABigRepositoryFinishes() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        try run("/usr/bin/git", ["init", "-q"], in: root)
        try manyFiles(2500, in: root.appendingPathComponent("src"))
        GitStatusService.shared.refresh(for: root)
        try await wait(10) { GitStatusService.shared.states.count >= 2500 }
        #expect(GitStatusService.shared.states.count == 2500, "git se quedó colgado")
    }

    @Test func zipsAFileWhoseNameStartsWithADash() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("-rf notas.txt")
        try Data("x".utf8).write(to: file)
        let zip = root.appendingPathComponent("a.zip"), out = root.appendingPathComponent("fuera")
        try ArchiveService.createZip(from: [file], at: zip)
        try ArchiveService.extract(zip, to: out)
        #expect(fm.fileExists(atPath: out.appendingPathComponent("-rf notas.txt").path))
    }

    // MARK: Renombrar

    @Test func renameCanChangeOnlyTheCase() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("foto.txt")
        try Data("x".utf8).write(to: file)
        let browser = model(root)
        browser.rename(file, to: "Foto.txt")
        #expect(browser.errorMessage == nil)
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["Foto.txt"])
        // Otro archivo con ese nombre sí impide renombrar.
        try Data("y".utf8).write(to: root.appendingPathComponent("otro.txt"))
        browser.rename(root.appendingPathComponent("otro.txt"), to: "Foto.txt")
        #expect(browser.errorMessage != nil)
    }

    @Test func batchRenameCanChangeOnlyTheCase() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        for name in ["uno.txt", "dos.txt"] { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
        let browser = model(root)
        try await wait { browser.items.count == 2 }
        browser.selection = Set(browser.items.map(\.url))
        var request = BatchRenameRequest()
        request.pattern = "{name}"; request.letterCase = .uppercase
        browser.batchRename(request)
        #expect(browser.errorMessage == nil)
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["DOS.txt", "UNO.txt"])
    }

    // «Informe v1.2.pdf»: el punto del nombre no es la extensión.
    @Test func batchRenameKeepsTheExtensionOfNamesWithDots() {
        let item = FileItem(url: URL(fileURLWithPath: "/x/Informe v1.2.pdf"), name: "Informe v1.2.pdf", isDirectory: false,
                            isSymbolicLink: false, size: 0, modified: nil, created: nil, kind: "PDF")
        func name(_ pattern: String) -> String? {
            var request = BatchRenameRequest(); request.pattern = pattern
            return BrowserModel.renamedFilename(for: item, request: request, index: 1)
        }
        #expect(name("{name}") == "Informe v1.2.pdf")
        #expect(name("{index} {name}") == "1 Informe v1.2.pdf")
        #expect(name("{name}.{ext}") == "Informe v1.2.pdf")
        #expect(name("{name}-{index}") == "Informe v1.2-1.pdf")
        #expect(name("copia.txt") == "copia.txt") // extensión escrita a mano
    }

    // MARK: Búsqueda

    @Test func hugeOrOddSizesInTheSearchDoNotCrash() async throws {
        await #expect(processExitsWith: .success) {
            for text in ["tamaño:>99999999999gb", "size:inf", "size:nan", "size:-inf", "size:1e400"] { _ = WindowsSearch.parse(text, enabled: true) }
        }
        #expect(WindowsSearch.parse("size:>10mb", enabled: true).filter.minBytes == 10_485_760)
    }

    // Buscar, abrir una carpeta de los resultados → se ve esa carpeta, no la búsqueda anterior.
    @Test func openingAFolderFromTheResultsShowsThatFolder() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("fotos")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("playa.jpg"))
        let browser = model(root)
        browser.usesSpotlight = false
        browser.searchText = "fotos"
        browser.updateSearch()
        try await wait { !browser.isSearching }
        let found = try #require(browser.displayedItems.first { $0.name == "fotos" })
        browser.open(found)
        try await wait { !browser.isLoading && !browser.items.isEmpty }
        #expect(browser.displayedItems.map(\.name) == ["playa.jpg"])
        #expect(browser.searchText.isEmpty && !browser.isSearching)
    }

    @Test func changingTabLeavesTheSearch() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for url in [a, b] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: a.appendingPathComponent("en-a.txt"))
        try Data("x".utf8).write(to: b.appendingPathComponent("en-b.txt"))
        let browser = model(a)
        browser.usesSpotlight = false
        try await wait { !browser.items.isEmpty }
        browser.searchText = "en-a"; browser.updateSearch()
        try await wait { !browser.isSearching && !browser.searchResults.isEmpty }
        browser.newTab(at: b)
        try await wait { !browser.isLoading && browser.items.map(\.name) == ["en-b.txt"] }
        #expect(browser.displayedItems.map(\.name) == ["en-b.txt"])
    }

    @Test func aDateInTheFutureIsNotLongAgo() {
        let now = Date()
        #expect(FileFilter.dateRange(of: now.addingTimeInterval(3 * 365 * 86_400), now: now) == .today)
        #expect(FileFilter.dateRange(of: now.addingTimeInterval(-3 * 365 * 86_400), now: now) == .older)
    }

    // MARK: Carpetas y ventanas

    @Test func aLinkToAFolderOpensInANewTab() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let real = root.appendingPathComponent("real"), link = root.appendingPathComponent("enlace")
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: real.appendingPathComponent("a.txt"))
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        let browser = model(root)
        browser.newTab(at: link)
        try await wait { !browser.isLoading && browser.items.map(\.name) == ["a.txt"] }
        #expect(browser.items.map(\.name) == ["a.txt"] && browser.errorMessage == nil)
        #expect(browser.currentURL.lastPathComponent == "real")
    }

    // Atrás hacia una carpeta borrada (con el aviso original): el historial no se descoloca.
    @Test func goingBackToADeletedFolderKeepsTheHistory() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for url in [a, b] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        let browser = model(a)
        browser.navigate(to: b)
        try fm.removeItem(at: a)
        browser.goBack()
        #expect(browser.currentURL.lastPathComponent == "b")
        #expect(browser.canGoBack && !browser.canGoForward)
    }

    @Test func folderSizeIncludesAppsAndLibraries() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("X.app/Contents")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try Data(count: 5000).write(to: app.appendingPathComponent("bin"))
        try Data(count: 10).write(to: root.appendingPathComponent("a.txt"))
        #expect(FolderSizeQueue.totalBytes(of: root) { false } == 5010)
        #expect(FileOperationManager.totalBytes(of: [root]) == 5010)
        #expect(QuickTransfer.totalBytes(of: [root], destination: root, move: false) { false } == 5010)
    }

    // Cerrar una ventana y abrir otra: la nueva no hereda el panel dividido de una ya cerrada.
    @Test func splitPaneStateDoesNotLeakToNewWindows() throws {
        let defaults = UserDefaults(suiteName: TestDefaults.name("borde"))!
        let panes = WindowSplitPanes(defaults: defaults)
        let home = fm.temporaryDirectory
        for _ in 0..<300 {
            autoreleasepool {
                let closed = BrowserModel(initialURL: home, restoresSession: false, defaults: defaults)
                panes.set(true, for: closed)
            }
            defaults.set(false, forKey: WindowSplitPanes.lastUsedKey)
            let fresh = BrowserModel(initialURL: home, restoresSession: false, defaults: defaults)
            if panes.isOn(fresh) { Issue.record("una ventana nueva heredó el panel dividido de una cerrada"); return }
        }
    }

    // MARK: Red

    @Test func aDamagedNetworkFileIsNotOverwritten() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("red.json")
        let text = #"{ "servers": [ { "name": "NAS", } ] }"#.replacingOccurrences(of: "]", with: "")
        try Data(text.utf8).write(to: file)
        _ = NetworkStore(file: file, legacy: UserDefaults(suiteName: TestDefaults.name("borde"))!)
        let saved = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).contains { (try? String(contentsOf: $0, encoding: .utf8)) == text }
        #expect(saved, "se perdió red.json por un error de escritura en el archivo")
    }

    @Test func savedConnectionsAreNeverDropped() throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let store = NetworkStore(file: root.appendingPathComponent("red.json"), legacy: UserDefaults(suiteName: TestDefaults.name("red"))!)
        for i in 1...40 { store.remember(SavedServer(host: "equipo\(i)")) }
        #expect(store.config.servers.count == 40)
    }

    @Test func hiddenFilesTheUserTurnedOnAreNotHiddenLater() async throws {
        let root = try temp()
        defer { try? fm.removeItem(at: root) }
        let browser = model(root)
        browser.toggleHiddenFiles()
        #expect(!browser.showHiddenFilesTemporarily(for: .milliseconds(50)), "no debería programar que se oculten")
        try await Task.sleep(for: .milliseconds(200))
        #expect(browser.showsHiddenFiles)
        browser.toggleHiddenFiles()
        #expect(browser.showHiddenFilesTemporarily(for: .milliseconds(50)))
        try await wait { !browser.showsHiddenFiles }
        #expect(!browser.showsHiddenFiles)
    }
}
