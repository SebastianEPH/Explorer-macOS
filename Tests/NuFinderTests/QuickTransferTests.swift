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

/// «Reemplazar» como Windows: carpetas que se juntan, sin duplicados ni Papelera.
@MainActor
@Suite(.serialized)
struct WindowsReplaceTests {
    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    private func run(move: Bool, on: Bool?) async throws -> (src: URL, dst: URL, root: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let src = root.appendingPathComponent("origen/Fotos"), dst = root.appendingPathComponent("destino/Fotos")
        try write("nuevo", src.appendingPathComponent("b.jpg"))
        try write("c", src.appendingPathComponent("c.jpg"))
        try write("sub-nuevo", src.appendingPathComponent("sub/x.txt"))
        try write("a", dst.appendingPathComponent("a.jpg"))
        try write("viejo", dst.appendingPathComponent("b.jpg"))
        try write("sub-y", dst.appendingPathComponent("sub/y.txt"))
        if let on { UserDefaults.standard.set(on, forKey: QuickTransfer.windowsReplaceKey) }
        defer { UserDefaults.standard.removeObject(forKey: QuickTransfer.windowsReplaceKey) }
        let manager = FileOperationManager()
        _ = await manager.perform(sources: [src], destination: dst.deletingLastPathComponent(), move: move, policy: .replace)
        #expect(manager.operations.first?.error == nil)
        return (src, dst, root)
    }

    @Test func moveReplaceJoinsFoldersWithoutDuplicates() async throws {
        let (src, dst, root) = try await run(move: true, on: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(read(dst.appendingPathComponent("a.jpg")) == "a")            // lo que ya estaba, se queda
        #expect(read(dst.appendingPathComponent("b.jpg")) == "nuevo")        // mismo nombre, sustituido
        #expect(read(dst.appendingPathComponent("c.jpg")) == "c")
        #expect(read(dst.appendingPathComponent("sub/x.txt")) == "sub-nuevo")
        #expect(read(dst.appendingPathComponent("sub/y.txt")) == "sub-y")
        #expect(!FileManager.default.fileExists(atPath: src.path))           // movido: no queda en el origen
        let names = try FileManager.default.contentsOfDirectory(atPath: dst.path).filter { !$0.hasPrefix(".") }.sorted()
        #expect(names == ["a.jpg", "b.jpg", "c.jpg", "sub"])                  // sin «b 2.jpg» ni temporales
        #expect(try FileManager.default.contentsOfDirectory(atPath: dst.deletingLastPathComponent().path) == ["Fotos"])
    }

    @Test func copyReplaceJoinsAndKeepsSource() async throws {
        let (src, dst, root) = try await run(move: false, on: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(read(dst.appendingPathComponent("b.jpg")) == "nuevo")
        #expect(read(dst.appendingPathComponent("a.jpg")) == "a")
        #expect(read(src.appendingPathComponent("b.jpg")) == "nuevo")
    }

    @Test func offKeepsOriginalBehaviour() async throws {
        UserDefaults.standard.set(false, forKey: QuickTransfer.windowsReplaceKey)
        #expect(!QuickTransfer.windowsReplace)
        #expect(DefaultSettings.mine[QuickTransfer.windowsReplaceKey] as? Bool == true)
    }
}
