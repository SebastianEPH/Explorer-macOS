import Foundation
import Testing
@testable import NuFinder

/// Archivos bloqueados (el «solo lectura» de Windows en exFAT, p. ej. los objetos de `.git`).
@MainActor
@Suite(.serialized)
struct LockedFilesTests {
    private func makeRepo(_ root: URL, _ name: String, _ text: String) throws -> URL {
        let objects = root.appendingPathComponent("\(name)/proyecto/.git/objects/24")
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        let file = objects.appendingPathComponent("235eb34c975670a0c2fe57886730fc4d219a2f")
        try Data(text.utf8).write(to: file)
        QuickTransfer.setLocked(file, true)
        return root.appendingPathComponent(name)
    }

    private func cleanUp(_ root: URL) {
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let u as URL in e { QuickTransfer.setLocked(u, false) }
        }
        try? FileManager.default.removeItem(at: root)
    }

    /// Mover y «Reemplazar» una carpeta con archivos bloqueados en los dos lados: sin error, sin duplicados.
    @Test func replaceMergesLockedGitObjects() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { cleanUp(root) }
        let src = try makeRepo(root.appendingPathComponent("origen"), "WEB", "nuevo")
        let dst = try makeRepo(root.appendingPathComponent("destino"), "WEB", "viejo")
        #expect(QuickTransfer.isLocked(src.appendingPathComponent("proyecto/.git/objects/24/235eb34c975670a0c2fe57886730fc4d219a2f")))
        UserDefaults.standard.set(true, forKey: QuickTransfer.windowsReplaceKey)
        defer { UserDefaults.standard.removeObject(forKey: QuickTransfer.windowsReplaceKey) }
        let manager = FileOperationManager()
        _ = await manager.perform(sources: [src], destination: dst.deletingLastPathComponent(), move: true, policy: .replace)
        #expect(manager.operations.first?.error == nil)
        let file = dst.appendingPathComponent("proyecto/.git/objects/24/235eb34c975670a0c2fe57886730fc4d219a2f")
        #expect((try? String(contentsOf: file, encoding: .utf8)) == "nuevo")
        #expect(QuickTransfer.isLocked(file))                                   // sigue bloqueado, como estaba
        #expect(!FileManager.default.fileExists(atPath: src.path))              // movido del todo
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        #expect(names == ["235eb34c975670a0c2fe57886730fc4d219a2f"])            // sin temporales
    }

    /// Mover un archivo bloqueado suelto a otra carpeta del mismo disco.
    @Test func movesALockedFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { cleanUp(root) }
        let file = root.appendingPathComponent("a/bloqueado.txt")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("b"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        QuickTransfer.setLocked(file, true)
        let manager = FileOperationManager()
        _ = await manager.perform(sources: [file], destination: root.appendingPathComponent("b"), move: true, policy: .keepBoth)
        #expect(manager.operations.first?.error == nil)
        let moved = root.appendingPathComponent("b/bloqueado.txt")
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(QuickTransfer.isLocked(moved))
    }
}
