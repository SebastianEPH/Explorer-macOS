import Foundation
import Testing
@testable import NuFinder

@MainActor
struct QuickTransferTests {
    private func makeTree(_ root: URL, folders: Int, files: Int) throws -> [URL] {
        try (1...folders).map { f in
            let dir = root.appendingPathComponent("carpeta\(f)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for i in 1...files { try Data(count: 10).write(to: dir.appendingPathComponent("a\(i).txt")) }
            return dir
        }
    }

    /// Mover en el mismo disco no recorre archivos: 0 bytes que contar.
    @Test func moveOnSameDiskCountsNothing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = try makeTree(root, folders: 3, files: 20)
        let dest = root.appendingPathComponent("destino")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        #expect(QuickTransfer.totalBytes(of: sources, destination: dest, move: true) { false } == 0)
        #expect(QuickTransfer.totalBytes(of: sources, destination: dest, move: false) { false } == 600)
        #expect(QuickTransfer.totalBytes(of: sources, destination: dest, move: false) { true } == 0)
    }

    /// Varias carpetas: la operación aparece al instante y se mueven todas.
    @Test func movingSeveralFoldersShowsAtOnceAndMovesAll() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = try makeTree(root, folders: 4, files: 300)
        let dest = root.appendingPathComponent("destino")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let manager = FileOperationManager()
        let task = Task { await manager.perform(sources: sources, destination: dest, move: true, policy: .keepBoth) }
        await Task.yield()
        #expect(!manager.operations.isEmpty) // ya se ve, sin esperar a contar
        let results = await task.value
        #expect(results.count == 4)
        #expect(manager.operations.first?.error == nil)
        for s in sources { #expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent(s.lastPathComponent).path)) }
    }

    /// Cancelar a mitad de copia: lo copiado se queda, el original intacto, y no sale error.
    @Test func cancellingKeepsWhatWasDone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeTree(root, folders: 1, files: 50)[0]
        let target = root.appendingPathComponent("copia")
        let control = TransferControl()
        final class Counter: @unchecked Sendable { var n = 0 }
        let copied = Counter()
        #expect(throws: CocoaError.self) {
            try ChunkedFileCopier.transfer(source: source, target: target, move: false, control: control) { _ in
                copied.n += 1
                if copied.n == 10 { control.cancel() }
            }
        }
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []
        #expect(kept.count >= 9 && kept.count < 50)
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.path).count == 50)
    }
}
