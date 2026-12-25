import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Pedir permisos sin perderse. Nada de aquí abre Configuración del Sistema ni toca los permisos reales.
@Suite(.serialized) @MainActor struct PermissionGuideTests {
    private final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var _state = PermissionState.denied, _later = false, _calls: [String] = []
        var state: PermissionState { get { lock.withLock { _state } } set { lock.withLock { _state = newValue } } }
        var later: Bool { get { lock.withLock { _later } } set { lock.withLock { _later = newValue } } }
        var calls: [String] { lock.withLock { _calls } }
        func call(_ name: String) { lock.withLock { _calls.append(name) } }

        var system: PermissionGuide.System {
            PermissionGuide.System(prepare: { self.call("limpia \($0.rawValue)") }, open: { self.call("abre \($0.rawValue)") }, state: { _ in self.state },
                                   grantedAfterRestart: { _ in self.later }, arm: { self.call("vigila \($0.rawValue)") }, disarm: { self.call("suelta") }, interval: .milliseconds(40))
        }
    }

    private func wait(_ seconds: Double = 5, until done: () -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 50) { if done() { return true }; try await Task.sleep(for: .milliseconds(20)) }
        return done()
    }

    // MARK: unitarias

    private let new: (String) -> String? = { ["ALL_FILES": "Acceso completo al disco", "FDA_ASK_BYPASS": "Invalidar protecciones", "ALL_FILES_FDA_WARNING_QUIT_NOW": "Salir ahora",
                                              "ACCESSIBILITY_ADD_BYPASS": "Anular protecciones", "LOCAL_NETWORK": "Red local"][$0] }
    private let old: (String) -> String? = { ["ALL_FILES": "Acceso total al disco", "QUIT_APP": "Salir y volver a abrir"][$0] }

    @Test func stepsUseTheNamesOnScreen() {
        let full = PermissionKind.fullDisk.steps(text: new)
        #expect(full.count == 4)
        #expect(full[0].contains("Acceso completo al disco") && full[1].contains("+") && full[2].contains("Invalidar protecciones") && full[3].contains("Salir ahora"))
        let before = PermissionKind.fullDisk.steps(text: old) // macOS anterior a 27.3: basta con activarlo en la lista
        #expect(before.count == 3 && before[2].contains("Salir y volver a abrir") && !before.joined().contains("protecciones"))
        #expect(PermissionKind.accessibility.steps(text: new).count == 2)
        #expect(PermissionKind.accessibility.steps(text: old).count == 1)
        for kind in PermissionKind.allCases { #expect(!kind.steps(text: { _ in nil }).isEmpty, "sin la tabla de macOS sigue habiendo pasos") }
    }

    @Test func namesComeFromTheLanguageOfTheMac() {
        let table: [String: Any] = ["en": ["ALL_FILES": "Full Disk Access"], "es": ["ALL_FILES": "Acceso total al disco"], "es_419": ["ALL_FILES": "Acceso completo al disco"], "LocProvenance": 1]
        #expect(SystemSettingsNames.pick(from: table, languages: ["es-PE", "en-US"])["ALL_FILES"] == "Acceso completo al disco")
        #expect(SystemSettingsNames.pick(from: table, languages: ["es-ES"])["ALL_FILES"] == "Acceso total al disco")
        #expect(SystemSettingsNames.pick(from: table, languages: ["ja"])["ALL_FILES"] == "Full Disk Access")
        #expect(SystemSettingsNames.pick(from: [:], languages: ["es"]).isEmpty)
        #expect(!SystemSettingsNames.app.isEmpty)
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 { // en los Mac de GitHub puede haber otra versión
            #expect(SystemSettingsNames.text("ALL_FILES") != nil && SystemSettingsNames.text("ACCESSIBILITY") != nil, "macOS cambió de sitio sus textos")
        }
    }

    @Test func onlyTheOnesWithoutPromptNeedTheGuide() {
        #expect(PermissionKind.allCases.filter(\.needsGuide) == [.fullDisk, .accessibility, .appManagement])
        for kind in PermissionKind.allCases where kind != .localNetwork { #expect(!PermissionsService.services(of: kind).isEmpty) }
        #expect(PermissionKind.fullDisk.settingsURL?.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
    }

    @Test func aRowJoinsSeveralAnswers() {
        #expect(PermissionsService.combined([.granted, .granted, .granted], all: true) == .granted)
        #expect(PermissionsService.combined([.granted, .unknown, .granted], all: true) == .unknown, "falta preguntar por una carpeta")
        #expect(PermissionsService.combined([.granted, .denied], all: false) == .denied)
        #expect(PermissionsService.combined([.granted, .unknown], all: false) == .granted, "USB sí, y nunca se usó un disco de red")
        #expect(PermissionsService.combined([.unknown, .unknown], all: false) == .unknown)
    }

    @Test func theWindowGoesNextToTheOther() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1130), size = CGSize(width: 440, height: 520)
        let centered = CGRect(x: 470, y: 300, width: 861, height: 625)
        let right = PermissionGuide.frame(size: size, beside: centered, in: screen)
        #expect(right.minX == 1341 && right.maxY == centered.maxY && !right.intersects(centered))
        let left = PermissionGuide.frame(size: size, beside: CGRect(x: 900, y: 300, width: 861, height: 625), in: screen)
        #expect(left.maxX == 890)
        let small = CGRect(x: 0, y: 0, width: 1200, height: 700)
        let tight = PermissionGuide.frame(size: size, beside: CGRect(x: 170, y: 40, width: 861, height: 625), in: small)
        #expect(small.contains(tight), "en una pantalla pequeña nunca se sale")
    }

    @Test func reopensOnlyWhenMacOSClosedIt() throws {
        #expect(PermissionReopener.shouldReopen(quitByAnotherApp: true, hasReason: false))
        #expect(!PermissionReopener.shouldReopen(quitByAnotherApp: false, hasReason: false), "⌘Q")
        #expect(!PermissionReopener.shouldReopen(quitByAnotherApp: true, hasReason: true), "apagar el Mac")
        let flag = FileManager.default.temporaryDirectory.appendingPathComponent("permiso-\(UUID().uuidString)")
        #expect(PermissionReopener.take(flag: flag) == nil)
        try Data("fullDisk".utf8).write(to: flag)
        #expect(PermissionReopener.take(flag: flag) == .fullDisk)
        #expect(!FileManager.default.fileExists(atPath: flag.path), "solo vale una vez")
        try Data("fullDisk".utf8).write(to: flag)
        #expect(PermissionReopener.take(flag: flag, now: Date().addingTimeInterval(1000)) == nil, "una señal vieja no abre nada")
    }

    /// El guion de verdad, con un programa cualquiera en lugar de Explorer y `touch` en lugar de `open`.
    @Test func theScriptWaitsAndOpens() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reabrir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, cancelled) in [("sigue", false), ("cancelado", true)] {
            let app = Process(); app.executableURL = URL(fileURLWithPath: "/bin/sleep"); app.arguments = ["30"]; try app.run()
            let flag = folder.appendingPathComponent("señal " + name), opened = folder.appendingPathComponent("abierta " + name)
            let watcher = try #require(PermissionReopener.arm(.fullDisk, pid: app.processIdentifier, app: opened.path, flag: flag, opener: "/usr/bin/touch"))
            try await Task.sleep(for: .milliseconds(700))
            #expect(!FileManager.default.fileExists(atPath: opened.path), "no abre nada mientras sigue abierta")
            if cancelled { PermissionReopener.disarm(flag: flag) }
            app.terminate()
            #expect(try await wait { !watcher.isRunning })
            #expect(FileManager.default.fileExists(atPath: opened.path) == !cancelled)
        }
    }

    // MARK: de flujo, con una ventana de verdad

    private func openSettings(_ guide: PermissionGuide) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 900, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: Color.clear.frame(minWidth: 780, minHeight: 720).permissionGuide(guide))
        window.setContentSize(NSSize(width: 900, height: 760))
        window.orderFront(nil)
        return window
    }

    // Solicitar → la ventana se encoge con los pasos → macOS lo concede → vuelve sola a su tamaño y lo cuenta.
    @Test func requestShowsStepsAndComesBackWhenGranted() async throws {
        let fake = Fake(), guide = PermissionGuide(system: fake.system), window = openSettings(guide)
        defer { window.close() }
        #expect(try await wait { guide.window === window })
        let normal = window.frame
        guide.start(.fullDisk)
        #expect(try await wait { fake.calls.count == 3 })
        #expect(fake.calls == ["limpia fullDisk", "vigila fullDisk", "abre fullDisk"], "primero se olvida la respuesta vieja")
        #expect(try await wait { abs(window.frame.width - 440) < 1 }, "ancho \(window.frame.width)")
        #expect(guide.active == .fullDisk && guide.status == .waiting)
        fake.later = true
        #expect(try await wait { guide.status == .needsRestart }, "concedido, pero hace falta reiniciar")
        fake.state = .granted
        #expect(try await wait { guide.active == nil })
        #expect(guide.outcome?.kind == .fullDisk && guide.outcome?.state == .granted)
        #expect(fake.calls.last == "suelta")
        #expect(try await wait { window.frame == normal }, "\(window.frame) ≠ \(normal)")
    }

    // Cancelar → como estaba, sin decir que se concedió; cerrar Ajustes también deja de esperar.
    @Test func cancelAndCloseStopWaiting() async throws {
        let fake = Fake(), guide = PermissionGuide(system: fake.system), window = openSettings(guide)
        #expect(try await wait { guide.window === window })
        let normal = window.frame
        guide.start(.accessibility)
        #expect(try await wait { abs(window.frame.width - 440) < 1 })
        guide.stop()
        #expect(try await wait { window.frame == normal })
        fake.state = .granted
        try await Task.sleep(for: .milliseconds(200))
        #expect(guide.active == nil && guide.outcome == nil)

        fake.state = .denied
        guide.start(.appManagement)
        #expect(try await wait { fake.calls.contains("abre appManagement") })
        window.contentViewController = nil // Ajustes cerrado
        window.close()
        #expect(try await wait { guide.active == nil }, "sigue esperando con Ajustes cerrado")
    }
}
