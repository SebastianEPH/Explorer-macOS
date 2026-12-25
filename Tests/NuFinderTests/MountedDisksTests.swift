import Foundation
import Testing
@testable import NuFinder

extension SidebarClickSuites {
    /// Disco quitado que se quedaba en la barra como copia del interno, y botón de expulsar.
    @Suite(.serialized) @MainActor
    struct MountedDisksTests {
        // Unitaria: una carpeta normal (lo que queda en /Volumes al quitar un disco) no es un disco.
        @Test func plainFolderIsNotADisk() throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Disco-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(!MountedDisks.isMounted(folder))
            #expect(!MountedDisks.isMounted(folder.appendingPathComponent("no-existe")))
            #expect(MountedDisks.isMounted(URL(fileURLWithPath: "/")))
        }

        // El fallo: macOS aún da la ruta del disco quitado, que ya es una carpeta del interno → salía
        // otra vez el disco interno. Solo debe quedar el de arranque.
        @Test func removedDiskStillListedByMacOSIsNotShown() throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Disco-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(HomeVolume.mounted(urls: [URL(fileURLWithPath: "/"), folder]).map(\.url.path) == ["/"])
        }

        // Unitaria: expulsar en todo lo externo o extraíble; nunca en el disco de arranque.
        @Test func ejectButtonOnExternalDisks() {
            #expect(MountedDisks.canEject(path: "/Volumes/SSD", isEjectable: false, isRemovable: false, isExternal: true))
            #expect(MountedDisks.canEject(path: "/Volumes/USB", isEjectable: true, isRemovable: true, isExternal: false))
            #expect(!MountedDisks.canEject(path: "/Volumes/Datos", isEjectable: false, isRemovable: false, isExternal: false))
            #expect(!MountedDisks.canEject(path: "/", isEjectable: true, isRemovable: true, isExternal: true))
        }

        // Flujo: disco conectado con un archivo en uso → dice quién lo usa; al soltarlo se expulsa
        // y desaparece de la lista.
        @Test func ejectSaysWhoIsUsingTheDiskAndThenWorks() async throws {
            let turn = try await TestDisk.turn(); defer { turn.release() }
            let name = "ExplorerFantasma"
            let volume = URL(fileURLWithPath: "/Volumes/\(name)")
            let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).dmg")
            defer {
                if MountedDisks.isMounted(volume) { _ = try? run("/usr/sbin/diskutil", ["eject", volume.path]).waitUntilExit() }
                try? FileManager.default.removeItem(at: image)
            }
            TestDisk.tool("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", name, image.path, "-attach"])
            let shown = try #require(HomeVolume.mounted().first { $0.url.path == volume.path })
            #expect(shown.name == name && shown.canEject)

            let file = volume.appendingPathComponent("a.txt")
            try Data("x".utf8).write(to: file)
            let holder = try run("/usr/bin/tail", ["-f", file.path])
            try await Task.sleep(for: .milliseconds(500))
            do {
                try await VolumeEject.eject(volume, attempts: 1)
                Issue.record("con un archivo abierto no debería expulsarse")
            } catch {
                #expect(VolumeEject.reason(error).contains("tail"), "\(error)")
            }
            #expect(!EjectingDisks.shared.contains(volume))
            holder.terminate()
            holder.waitUntilExit()

            try await VolumeEject.eject(volume, attempts: 3)
            #expect(!HomeVolume.mounted().contains { $0.url.path == volume.path })
        }

        private func run(_ path: String, _ arguments: [String]) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
    }
}
