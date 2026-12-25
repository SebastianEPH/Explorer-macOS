import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Ventanas de «Extrayendo…», «Copiando…»: tienen que cerrarse solas aunque el trabajo dure un instante.
@Suite(.serialized) @MainActor
struct ProgressSheetTests {
    private func openWindow(_ name: String) async throws -> (NSWindow, BrowserModel, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Progress-\(UUID().uuidString)/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(500))
        return (window, browser, root)
    }

    private func closes(_ window: NSWindow, within seconds: Double) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) {
            try await Task.sleep(for: .milliseconds(50))
            if window.sheets.isEmpty { // y sigue cerrada
                try await Task.sleep(for: .milliseconds(700))
                if window.sheets.isEmpty { return true }
            }
        }
        return false
    }

    // El trabajo termina mientras la ventana todavía se está abriendo.
    @Test func detailSheetClosesHoweverFastTheWorkEnds() async throws {
        let (window, browser, _) = try await openWindow("tiempos")
        defer { window.close() }
        for delay in [0, 1, 10, 30, 60, 120, 200, 300, 450, 800] {
            browser.detailTitle = "Extrayendo"; browser.detailText = ""
            try await Task.sleep(for: .milliseconds(delay))
            browser.detailTitle = nil
            #expect(try await closes(window, within: 2), "se quedó abierta al terminar a los \(delay) ms")
            for sheet in window.sheets { window.endSheet(sheet) }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    // Flujo: clic en «Extraer aquí» con un zip pequeño y uno con muchos archivos → aparece la carpeta y la ventana se va.
    @Test(arguments: [1, 3000]) func extractingClosesItsWindow(files: Int) async throws {
        let (window, browser, root) = try await openWindow("extraer")
        defer { window.close() }
        let source = root.deletingLastPathComponent().appendingPathComponent("Paquete", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for i in 0..<files { try Data("hola \(i)".utf8).write(to: source.appendingPathComponent("archivo \(i).txt")) }
        try ArchiveService.createZip(from: [source], at: root.appendingPathComponent("Paquete.zip"))
        browser.reload()
        for _ in 0..<40 where browser.items.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        browser.selection = [try #require(browser.items.first?.url)]
        browser.extractSelectedArchives()
        for _ in 0..<200 where browser.detailTitle != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(browser.detailTitle == nil && browser.errorMessage == nil)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Paquete/Paquete/archivo 0.txt").path))
        #expect(try await closes(window, within: 2), "la ventana «Extrayendo…» sigue abierta")
    }

    // Copiar algo pequeño: la operación acaba antes de que se dibuje la ventana de operaciones.
    @Test func smallCopyClosesTheOperationsPanel() async throws {
        let (window, browser, root) = try await openWindow("copiar")
        defer { window.close() }
        let file = root.deletingLastPathComponent().appendingPathComponent("nota.txt")
        try Data("hola".utf8).write(to: file)
        let operations = try #require(KeyWindowFocus.shared.operations(for: window))
        for name in ["una", "dos", "tres"] {
            let destination = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            _ = await operations.perform(sources: [file], destination: destination, move: false)
            #expect(try await closes(window, within: 4), "la ventana de operaciones sigue abierta (\(name))")
            #expect(!operations.showsDetails)
        }
    }

    // Lo pequeño puede acabar antes de que el panel llegue a dibujarse: entonces no veía nada en marcha y no se cerraba nunca.
    @Test func panelClosesEvenIfTheWorkEndedBeforeItAppeared() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("panel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("destino"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("nota.txt")
        try Data("hola".utf8).write(to: file)
        let operations = FileOperationManager()
        _ = await operations.perform(sources: [file], destination: root.appendingPathComponent("destino"), move: false)
        #expect(operations.showsDetails && operations.operations.first?.finishedAt != nil)
        func show() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: OperationsPanelView().environmentObject(operations))
            window.orderFront(nil)
            return window
        }
        let window = show()
        #expect(try await wait(4) { !operations.showsDetails }, "el panel no se cierra")
        window.close()

        // Abierto a mano para mirar algo que terminó hace rato: se queda.
        _ = await operations.perform(sources: [file], destination: root, move: false, policy: .keepBoth)
        try await Task.sleep(for: .seconds(2.2))
        operations.showsDetails = true
        let again = show()
        try await Task.sleep(for: .seconds(1.5))
        #expect(operations.showsDetails)
        again.close()
    }

    // MARK: con progreso (`archive.showsProgress`)

    @Test func sizesAndTimesAreRead() {
        #expect(ArchiveSize.zipTotal("3 files, 5396809169 bytes uncompressed, 2378700541 bytes compressed:  55.9%") == 5_396_809_169)
        #expect(ArchiveSize.zipTotal("Empty zipfile.") == nil)
        #expect(ArchiveSize.tarTotal("-rw-r--r--  0 0      0       67519 Jun 29 14:24 PS2/a b.txt\ndrwxr-xr-x  0 0 0 0 Jun 29 13:45 PS2\n-rw-r--r--  0 0 0 5396742144 Jun 29 14:26 PS2/x.iso") == 5_396_809_663)
        let job = ArchiveJob(extracting: true)
        job.begin("x.rar", number: 1, of: 1)
        #expect(job.fraction == nil && job.remaining() == nil, "sin total no se inventa nada")
        job.total = 1000; job.done = 250
        #expect(job.fraction == 0.25)
        #expect(abs((job.remaining(now: job.started.addingTimeInterval(10)) ?? 0) - 30) < 0.01)
        job.done = 5000
        #expect(job.fraction == 1, "nunca pasa del 100 %")
        #expect(UserDefaults(suiteName: TestDefaults.name("Progress"))!.bool(forKey: ArchiveJob.key) == false)
        #expect(DefaultSettings.mine[ArchiveJob.key] as? Bool == true)
    }

    private func withProgress(_ body: () async throws -> Void) async throws {
        UserDefaults.standard.register(defaults: [ArchiveJob.key: true, ArchiveFormats.key: true])
        defer { UserDefaults.standard.register(defaults: [ArchiveJob.key: false, ArchiveFormats.key: false]) }
        try await body()
    }

    /// Un .tar.bz2 que tarda unos segundos en extraerse: datos al azar (con ceros, 3 GB salían en 0,4 s y no daba tiempo a cancelar).
    nonisolated private static let size = 60_000_000
    private func slowArchive(in root: URL) async throws {
        let folder = root.deletingLastPathComponent().path, archive = root.appendingPathComponent("juego.tar.bz2").path
        await Task.detached {
            _ = TestDisk.tool("/bin/sh", ["-c", "cd '\(folder)' && head -c \(Self.size) /dev/urandom > grande.iso && /usr/bin/tar -cjf '\(archive)' grande.iso && rm grande.iso"], limit: 60)
        }.value
        #expect(FileManager.default.fileExists(atPath: archive))
    }

    private func select(_ names: [String], in browser: BrowserModel) async throws {
        browser.reload()
        for _ in 0..<60 where browser.items.count < names.count { try await Task.sleep(for: .milliseconds(50)) }
        browser.selection = Set(browser.items.filter { names.contains($0.name) }.map(\.url))
        #expect(browser.selection.count == names.count)
    }

    private func wait(_ seconds: Double, until done: () -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) { if done() { return true }; try await Task.sleep(for: .milliseconds(50)) }
        return done()
    }

    // Flujo: extraer algo grande → sale la ventana con avance → segundo plano → se cancela: no queda nada a medias → se repite y termina sola.
    @Test func bigArchiveShowsProgressAndCanBeCancelled() async throws {
        try await withProgress {
            let (window, browser, root) = try await openWindow("progreso")
            defer { window.close() }
            try await slowArchive(in: root)
            try await select(["juego.tar.bz2"], in: browser)
            let output = root.appendingPathComponent("juego")

            browser.extractSelectedArchives()
            #expect(try await wait(3) { window.sheets.count == 1 }, "no sale la ventana de progreso")
            let job = try #require(browser.archiveJobs.first)
            #expect(try await wait(20) { job.done > 0 }, "no avanza")
            job.cancel() // en cuanto empieza a escribir: si se espera más, en un Mac rápido ya ha terminado
            #expect(try await wait(5) { browser.archiveJobs.isEmpty && window.sheets.isEmpty }, "al cancelar no se cierra")
            #expect(browser.errorMessage == nil, "cancelar no es un error")
            #expect(!FileManager.default.fileExists(atPath: output.path), "lo que estaba a medias se borra")

            browser.extractSelectedArchives()
            #expect(try await wait(3) { window.sheets.count == 1 })
            let second = try #require(browser.archiveJobs.first)
            second.isShown = false; second.inBackground = true; browser.objectWillChange.send() // «Continuar en segundo plano»
            #expect(try await wait(3) { window.sheets.isEmpty })
            #expect(!browser.archiveJobs.isEmpty, "sigue trabajando")
            #expect(try await wait(20) { second.total == Int64(Self.size) }, "no sabe cuánto ocupará")
            browser.selection = []
            #expect(try await wait(40) { browser.archiveJobs.isEmpty })
            #expect(try FileManager.default.attributesOfItem(atPath: output.appendingPathComponent("grande.iso").path)[.size] as? Int == Self.size)
            #expect(browser.selection.isEmpty, "en segundo plano no cambia la selección")
            #expect(browser.errorMessage == nil)
        }
    }

    // Flujo: un zip pequeño no enseña ninguna ventana; uno bueno se queda aunque el siguiente esté dañado, y se avisa.
    @Test func smallArchivesAndErrors() async throws {
        try await withProgress {
            let (window, browser, root) = try await openWindow("errores")
            defer { window.close() }
            let file = root.deletingLastPathComponent().appendingPathComponent("nota.txt")
            try Data("hola".utf8).write(to: file)
            try ArchiveService.createZip(from: [file], at: root.appendingPathComponent("a.zip"))
            try Data("esto no es un zip".utf8).write(to: root.appendingPathComponent("b.zip"))
            try await select(["a.zip", "b.zip"], in: browser)
            browser.extractSelectedArchives()
            #expect(try await wait(10) { browser.archiveJobs.isEmpty })
            #expect(browser.errorMessage?.contains("b.zip") == true)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("a/nota.txt").path), "el que salió bien se queda")
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("b").path))
            browser.errorMessage = nil
            #expect(try await closes(window, within: 3))
            try await select(["a.zip"], in: browser)
            browser.extractSelectedArchives()
            #expect(try await wait(10) { browser.archiveJobs.isEmpty })
            #expect(browser.selection.count == 1 && browser.selection.first?.pathExtension != "zip", "queda seleccionada la carpeta nueva")
        }
    }

    // Comprimir también se puede cancelar, y no deja su archivo temporal.
    @Test func cancelledCompressionLeavesNothing() async throws {
        try await withProgress {
            let (window, browser, root) = try await openWindow("comprimir")
            defer { window.close() }
            let big = root.appendingPathComponent("grande.bin")
            FileManager.default.createFile(atPath: big.path, contents: nil)
            let handle = try FileHandle(forWritingTo: big)
            try handle.truncate(atOffset: 8_000_000_000); try handle.close()
            try await select(["grande.bin"], in: browser)
            browser.createArchiveFromSelection()
            #expect(try await wait(3) { window.sheets.count == 1 })
            try #require(browser.archiveJobs.first).cancel()
            #expect(try await wait(5) { browser.archiveJobs.isEmpty && window.sheets.isEmpty })
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0 != ".DS_Store" } == ["grande.bin"])
            #expect(browser.errorMessage == nil)
        }
    }
}
