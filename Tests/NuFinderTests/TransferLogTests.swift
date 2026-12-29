import Foundation
import Testing
@testable import NuFinder

@MainActor
struct TransferLogTests {
    private func folder() throws -> (root: URL, source: URL, target: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Log-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("Fotos/viaje", isDirectory: true)
        let target = root.appendingPathComponent("Destino", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: source.appendingPathComponent("a.txt"))
        try Data("b".utf8).write(to: source.deletingLastPathComponent().appendingPathComponent("b.txt"))
        return (root, source.deletingLastPathComponent(), target)
    }

    @Test func keepsOnlyTheLastLinesButCountsAll() {
        let log = TransferLog()
        for i in 1...3000 { log.finished(URL(fileURLWithPath: "/x/\(i)")) }
        let data = log.snapshot
        #expect(data.total == 3000 && data.lines.count <= TransferLog.limit + 200)
        #expect(data.lines.last?.number == 3000 && data.lines.last?.name == "3000")
    }

    // Flujo: copiar una carpeta → el registro tiene cada archivo con su ruta → «Quitar terminadas» lo suelta.
    @Test func copyingAFolderLogsEveryFile() async throws {
        let (root, source, target) = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let operations = FileOperationManager()
        _ = await operations.perform(sources: [source], destination: target, move: false)
        let id = try #require(operations.operations.first?.id)
        let data = try #require(operations.logs[id]).snapshot
        #expect(Set(data.lines.map(\.name)) == ["Fotos/b.txt", "Fotos/viaje/a.txt"])
        #expect(data.active.isEmpty)
        operations.clearCompleted()
        #expect(operations.logs.isEmpty)
    }

    @Test func badgeOnlyWhileRunningOrFailed() {
        var operation = FileOperation(id: UUID(), sourceURLs: [], sourceNames: [], destination: URL(fileURLWithPath: "/"),
                                      isMove: true, completedBytes: 25, totalBytes: 100, currentItem: "", startedAt: Date())
        #expect(TransferLogSettings.badge([operation])?.fraction == 0.25)
        operation.finishedAt = Date()
        #expect(TransferLogSettings.badge([operation]) == nil)
        operation.error = "x"
        #expect(TransferLogSettings.badge([operation])?.failed == 1)
        #expect(TransferLogSettings.badge([]) == nil)
    }
}
