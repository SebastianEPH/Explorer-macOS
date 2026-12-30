import Foundation
import Testing
@testable import NuFinder

extension WindowsReplaceTests { // en serie con las que cambian «Reemplazar como Windows»
    /// Mover y copiar nunca pueden perder archivos, tampoco cuando fallan a mitad.
    @MainActor
    @Suite(.serialized)
    struct TransferSafetyTests {
        private let fm = FileManager.default

        private func temp() throws -> URL {
            let url = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Seguro-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        private func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1 }

        // Flujo: mover una carpeta a otro disco que se llena a mitad. Cada archivo tiene que seguir
        // entero en uno de los dos lados (antes: los ya movidos se borraban de los dos).
        @Test func diskFullWhileMovingLosesNothing() async throws {
            let root = try temp()
            defer { try? fm.removeItem(at: root) }
            let folder = root.appendingPathComponent("Fotos")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for i in 1...10 { try Data(count: 900_000).write(to: folder.appendingPathComponent("f\(i).bin")) }
            try await TestDisk.withSmallDisk { disk in
                let manager = FileOperationManager()
                _ = await manager.perform(sources: [folder], destination: disk, move: true, policy: .keepBoth)
                #expect(manager.operations.first?.error != nil, "el disco no se llenó: la prueba no vale")
                let target = disk.appendingPathComponent("Fotos")
                let lost = (1...10).filter { i in
                    size(folder.appendingPathComponent("f\(i).bin")) != 900_000 && size(target.appendingPathComponent("f\(i).bin")) != 900_000
                }
                #expect(lost.isEmpty, "archivos perdidos: \(lost)")
                // Ni archivos a medias en el destino.
                let sizes = ((try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)) ?? []).map(size)
                #expect(sizes.allSatisfy { $0 == 900_000 })
            }
        }

        // Reemplazar un paquete (.app) en otro disco y cancelar a mitad: el original no se toca.
        @Test func cancellingAReplaceBetweenDisksKeepsTheSource() async throws {
            let root = try temp()
            defer { try? fm.removeItem(at: root); UserDefaults.standard.removeObject(forKey: QuickTransfer.windowsReplaceKey) }
            UserDefaults.standard.set(true, forKey: QuickTransfer.windowsReplaceKey)
            let app = root.appendingPathComponent("Prueba.app")
            try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            for i in 1...6 { try Data(count: 1000).write(to: app.appendingPathComponent("Contents/\(i).bin")) }
            try await TestDisk.withSmallDisk { disk in
                let old = disk.appendingPathComponent("Prueba.app/Contents")
                try fm.createDirectory(at: old, withIntermediateDirectories: true)
                try Data("vieja".utf8).write(to: old.appendingPathComponent("v.txt"))
                let control = TransferControl()
                final class Counter: @unchecked Sendable { var n = 0 }
                let counter = Counter()
                #expect(throws: (any Error).self) {
                    try QuickTransfer.transfer(source: app, target: disk.appendingPathComponent("Prueba.app"), move: true, control: control) { _ in
                        counter.n += 1
                        if counter.n == 3 { control.cancel() }
                    }
                }
                let left = try fm.contentsOfDirectory(atPath: app.appendingPathComponent("Contents").path)
                #expect(left.count == 6, "se perdieron \(6 - left.count) archivos del original")
                #expect(fm.fileExists(atPath: old.appendingPathComponent("v.txt").path))
            }
        }

        // Mover una carpeta a otro disco con un archivo que no se puede leer: lo ya movido está en el destino,
        // el ilegible sigue en su sitio y no queda uno vacío con su nombre.
        @Test func unreadableFileWhileMovingLosesNothing() async throws {
            let root = try temp()
            defer { try? fm.removeItem(at: root) }
            let folder = root.appendingPathComponent("Docs")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for i in 1...5 { try Data("n\(i)".utf8).write(to: folder.appendingPathComponent("\(i).txt")) }
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("roto").path, withDestinationPath: "no-existe")
            let locked = folder.appendingPathComponent("3.txt")
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            try await TestDisk.withSmallDisk { disk in
                let manager = FileOperationManager()
                _ = await manager.perform(sources: [folder], destination: disk, move: true, policy: .keepBoth)
                #expect(manager.operations.first?.error != nil)
                let target = disk.appendingPathComponent("Docs")
                for i in 1...5 {
                    let sides = [folder, target].map { size($0.appendingPathComponent("\(i).txt")) }
                    #expect(sides.contains(2), "\(i).txt se perdió")
                    #expect(!sides.contains(0), "quedó un \(i).txt vacío")
                }
            }
        }

        // El original no se puede borrar (disco de solo lectura): la copia se queda y se explica.
        @Test func movingFromAReadOnlyPlaceKeepsTheCopy() async throws {
            let root = try temp()
            let folder = root.appendingPathComponent("Fijos")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("a.txt"))
            try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path); try? fm.removeItem(at: root) }
            try await TestDisk.withSmallDisk { disk in
                let manager = FileOperationManager()
                _ = await manager.perform(sources: [folder.appendingPathComponent("a.txt")], destination: disk, move: true, policy: .keepBoth)
                #expect(manager.operations.first?.error?.contains("original") == true, "\(manager.operations.first?.error ?? "sin error")")
                #expect(size(disk.appendingPathComponent("a.txt")) == 1 && size(folder.appendingPathComponent("a.txt")) == 1)
            }
        }

        // Explorer se cerró a mitad: el destino no se borra nunca, y lo movido a medias vuelve a verse.
        @Test func reopeningAfterAnInterruptedTransferDeletesNothingUseful() throws {
            let root = try temp()
            defer { try? fm.removeItem(at: root) }
            func entry(_ name: String, move: Bool) throws -> JournalEntry {
                let folder = root.appendingPathComponent(name)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                return JournalEntry(id: UUID(), sourcePath: root.appendingPathComponent("origen").path,
                                    targetPath: folder.appendingPathComponent("Fotos").path, isMove: move, createdAt: Date())
            }
            try fm.createDirectory(at: root.appendingPathComponent("origen"), withIntermediateDirectories: true)
            let moved = try entry("a", move: true), copied = try entry("b", move: false), finished = try entry("c", move: false)
            for (item, name) in [(moved, ".nufinder-partial-1"), (copied, ".nufinder-partial-2"), (finished, "Fotos")] {
                let folder = URL(fileURLWithPath: item.targetPath).deletingLastPathComponent().appendingPathComponent(name)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("x".utf8).write(to: folder.appendingPathComponent("1.jpg"))
            }
            InterruptedTransfers.recover([moved, copied, finished])
            #expect(try fm.subpathsOfDirectory(atPath: root.appendingPathComponent("a").path).sorted() == ["Fotos", "Fotos/1.jpg"])
            #expect(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("b").path).isEmpty)
            #expect(fm.fileExists(atPath: finished.targetPath + "/1.jpg"), "se borró una copia terminada")
        }

        @Test func testsDoNotUseTheRealJournal() {
            let real = URL(fileURLWithPath: "/x/operation-journal.json")
            #expect(InterruptedTransfers.journalFile(real) != real)
        }

        // Copiar una carpeta dentro de sí misma: se avisa y no se crea nada (antes se copiaba en bucle).
        @Test func copyingAFolderIntoItselfIsRefused() async throws {
            let root = try temp()
            defer { TestDisk.tool("/bin/rm", ["-rf", root.path]) }
            let folder = root.appendingPathComponent("A")
            try fm.createDirectory(at: folder.appendingPathComponent("B"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("x.txt"))
            for destination in [folder, folder.appendingPathComponent("B")] {
                let manager = FileOperationManager()
                _ = await manager.perform(sources: [folder], destination: destination, move: false, policy: .keepBoth)
                #expect(manager.operations.first?.error?.contains(String(localized: "A folder can’t be copied into itself or one of its subfolders.")) == true, "\(manager.operations.first?.error ?? "sin error")")
            }
            #expect(try fm.contentsOfDirectory(atPath: folder.path).sorted() == ["B", "x.txt"])
            #expect(try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("B").path).isEmpty)
            // Duplicarla a su lado sí se puede.
            let manager = FileOperationManager()
            let copies = await manager.perform(sources: [folder], destination: root, move: false, policy: .keepBoth)
            #expect(copies.count == 1 && manager.operations.first?.error == nil)
        }
    }
}
