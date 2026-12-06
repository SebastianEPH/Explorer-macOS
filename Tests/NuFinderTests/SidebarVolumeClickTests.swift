import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Las pruebas que pulsan filas de la barra lateral van en serie entre sí: una monta un disco
/// (cambia las filas de «Ubicaciones») y otra cuenta filas para encontrar «Red».
@Suite(.serialized) @MainActor
struct SidebarClickSuites {}

extension SidebarClickSuites {
    /// Discos en «Ubicaciones»: el clic en la fila tiene que entrar en el disco.
    /// Antes la fila era un botón `.plain` con una `ProgressView` (AppKit) dentro y, en los discos
    /// externos, un botón de expulsar con `.help(...)`: la etiqueta flotante se quedaba el clic de la
    /// fila. No entraba; había que cambiar de ventana. Cada clic va en su propio proceso (`SidebarClicker`).
    @Suite(.serialized) @MainActor
    struct SidebarVolumeClickTests {
        // Unitaria: la fila del disco no lleva vistas de AppKit que se queden el clic (la barra es de SwiftUI).
        @Test func volumeRowHasNoAppKitControls() async throws {
            let row = SidebarVolumeRow(name: "Disco", symbol: "externaldrive", usedFraction: 0.4, isCurrent: false,
                                       ejectHelp: "Expulsar", open: {}, eject: {})
            let host = NSHostingView(rootView: row.frame(width: 200))
            host.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            #expect(SidebarClicker.views(NSProgressIndicator.self, in: host).isEmpty)
            #expect(SidebarClicker.views(NSButton.self, in: host).isEmpty)
        }

        // Completa: clic en el nombre del disco de arranque, en su barra de espacio y en el hueco de la fila → entra.
        @Test func clickOnVolumeName() async {
            await #expect(processExitsWith: .success) {
                try await Task { @MainActor in
                    let (_, browser) = try await SidebarClicker.click(locationsOffset: 0, x: 40, dy: -6)
                    exit(browser.currentURL.path == SidebarClicker.volumes.first?.path ? 0 : 1)
                }.value
            }
        }

        @Test func clickOnVolumeUsageBar() async {
            await #expect(processExitsWith: .success) {
                try await Task { @MainActor in
                    let (_, browser) = try await SidebarClicker.click(locationsOffset: 0, x: 60, dy: 9)
                    exit(browser.currentURL.path == SidebarClicker.volumes.first?.path ? 0 : 1)
                }.value
            }
        }

        @Test func clickOnVolumeRowGap() async {
            await #expect(processExitsWith: .success) {
                try await Task { @MainActor in
                    let (_, browser) = try await SidebarClicker.click(locationsOffset: 0, x: 150, dy: 0)
                    exit(browser.currentURL.path == SidebarClicker.volumes.first?.path ? 0 : 1)
                }.value
            }
        }

        // Flujo: se conecta un disco externo (imagen de disco) → sale en la barra lateral → clic → entra en él;
        // y el icono de expulsar de esa misma fila sigue expulsándolo.
        @Test func connectingAnExternalDiskAndClickingItEntersIt() async throws {
            let name = "ExplorerPrueba"
            let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).dmg")
            let attach = Self.tool("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", name, image.path, "-attach"])
            defer {
                if FileManager.default.fileExists(atPath: "/Volumes/\(name)") { _ = Self.tool("/usr/sbin/diskutil", ["eject", "/Volumes/\(name)"]) }
                try? FileManager.default.removeItem(at: image)
            }
            try #require(attach == 0 && FileManager.default.fileExists(atPath: "/Volumes/\(name)"), "no se pudo montar la imagen de disco")
            try await Task.sleep(for: .milliseconds(500))
            await #expect(processExitsWith: .success, "clic en el nombre del disco externo") {
                try await Task { @MainActor in
                    guard let index = SidebarClicker.volumes.firstIndex(where: { $0.lastPathComponent == "ExplorerPrueba" }) else { exit(2) }
                    let (_, browser) = try await SidebarClicker.click(locationsOffset: index, x: 40, dy: -6)
                    exit(browser.currentURL.lastPathComponent == "ExplorerPrueba" ? 0 : 1)
                }.value
            }
            await #expect(processExitsWith: .success, "clic en el icono de expulsar") {
                try await Task { @MainActor in
                    guard let index = SidebarClicker.volumes.firstIndex(where: { $0.lastPathComponent == "ExplorerPrueba" }) else { exit(2) }
                    _ = try await SidebarClicker.click(locationsOffset: index, x: -9, dy: 0)
                    for _ in 0..<40 where FileManager.default.fileExists(atPath: "/Volumes/ExplorerPrueba") {
                        try await Task.sleep(for: .milliseconds(200))
                    }
                    exit(FileManager.default.fileExists(atPath: "/Volumes/ExplorerPrueba") ? 1 : 0)
                }.value
            }
        }

        private static func tool(_ path: String, _ arguments: [String]) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
    }
}
