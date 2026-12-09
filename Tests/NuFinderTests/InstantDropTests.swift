import AppKit
import UniformTypeIdentifiers
import Testing
@testable import NuFinder

@MainActor
struct InstantDropTests {
    @Test func dropReadsEveryDraggedPathAtOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let urls = (1...3).map { dir.appendingPathComponent("carpeta\($0)") }
        for url in urls { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: dir) }
        let board = NSPasteboard(name: .init("explorer.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        // Igual que al arrastrar varias desde Explorer.
        FileDragPayload.replaceDragPasteboard(with: urls, pasteboard: board)
        board.clearContents(); board.writeObjects(urls.map { $0 as NSURL })
        #expect(InstantDrop.urls(from: board).map(\.lastPathComponent) == ["carpeta1", "carpeta2", "carpeta3"])
    }

    @Test func dropFallsBackToExplorerSelection() throws {
        let urls = [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")]
        let board = NSPasteboard(name: .init("explorer.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let item = NSPasteboardItem()
        item.setData(try JSONEncoder().encode(FileDragPayload(urls: urls)), forType: .init(UTType.freeloaderFileSelection.identifier))
        board.writeObjects([item])
        #expect(InstantDrop.urls(from: board) == urls)
    }
}
