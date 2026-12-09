import AppKit
import Foundation
import Testing
@testable import NuFinder

@MainActor
@Suite(.serialized)
struct WindowsLikeFilesTests {
    @Test func shiftCopiesOnlyWhenEnabled() {
        #expect(DragCopy.isCopy([.option], shift: false))          // original
        #expect(!DragCopy.isCopy([.shift], shift: false))          // apagado: ⇧ mueve, como antes
        #expect(DragCopy.isCopy([.shift], shift: true))
        #expect(!DragCopy.isCopy([], shift: true))                  // sin teclas: mover
        #expect(DefaultSettings.mine[DragCopy.shiftKey] as? Bool == true)
        #expect(DefaultSettings.mine[CutState.key] as? Bool == true)
    }

    /// Cortar → se marca; copiar otra cosa o pegar → deja de estar atenuado.
    @Test func cutStateFollowsTheClipboard() async throws {
        let saved = (SharedClipboard.urls, SharedClipboard.isCut)
        defer { SharedClipboard.urls = saved.0; SharedClipboard.isCut = saved.1 }
        let file = URL(fileURLWithPath: "/tmp/explorer-cut-test.txt")
        SharedClipboard.urls = [file]; SharedClipboard.isCut = true
        try await Task.sleep(for: .milliseconds(50))
        #expect(CutState.shared.isCut(file))
        SharedClipboard.isCut = false; SharedClipboard.urls = [file]           // «Copiar» lo mismo
        try await Task.sleep(for: .milliseconds(50))
        #expect(!CutState.shared.isCut(file))
    }

    /// Flujo: en una ventana real, ⌘X sobre un archivo lo deja atenuado y pegar lo devuelve.
    @Test func cuttingInAWindowDimsTheFile() async throws {
        let saved = (SharedClipboard.urls, SharedClipboard.isCut)
        defer { SharedClipboard.urls = saved.0; SharedClipboard.isCut = saved.1 }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("destino"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("informe.txt"))
        defer { try? FileManager.default.removeItem(at: dir) }
        let browser = BrowserModel()
        browser.navigate(to: dir)
        for _ in 0..<50 where !browser.items.contains(where: { $0.name == "informe.txt" }) { try await Task.sleep(for: .milliseconds(50)) }
        let item = try #require(browser.items.first { $0.name == "informe.txt" })
        browser.selection = [item.url]
        browser.cutSelection()
        try await Task.sleep(for: .milliseconds(50))
        #expect(CutState.shared.isCut(item.url))
        await browser.paste(into: dir.appendingPathComponent("destino"), operations: FileOperationManager())
        try await Task.sleep(for: .milliseconds(50))
        #expect(!CutState.shared.isCut(item.url))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("destino/informe.txt").path))
    }
}
