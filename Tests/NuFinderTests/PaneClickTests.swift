import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Clic en una fila del panel derecho fuera del nombre: el recuadro se quedaba el clic y el panel no
/// pasaba a ser el activo, así que ⌘C, ⌘X y ⌘V actuaban sobre el otro.
@Suite(.serialized) @MainActor
struct PaneClickTests {
    @Test func clickingBesideTheNameActivatesThatPane() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("Activo-\(UUID().uuidString)", isDirectory: true)
        let right = root.appendingPathComponent("derecha", isDirectory: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: right.appendingPathComponent("a.txt"))
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        window.setContentSize(NSSize(width: 1400, height: 700))
        let left = try #require(KeyWindowFocus.shared.browser(for: window))
        left.viewMode = .list
        window.makeKeyAndOrderFront(nil)
        SplitOpenRequest.shared.open(right, from: left)
        defer { WindowSplitPanes.shared.set(false, for: left) }
        for _ in 0..<40 where PaneDialogs.secondary(of: left)?.items.isEmpty != false { try await Task.sleep(for: .milliseconds(50)) }
        let other = try #require(PaneDialogs.secondary(of: left))
        other.viewMode = .list
        try await Task.sleep(for: .seconds(2))
        let installer = try #require(SidebarClicker.views(TableMarqueeInstaller.InstallerView.self, in: window.contentView!)
            .max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
        let table = try #require(SidebarClicker.views(NSTableView.self, in: window.contentView!).filter { $0.tableColumns.count >= 3 }
            .max { $0.convert($0.bounds, to: nil).maxX < $1.convert($1.bounds, to: nil).maxX })
        let point = table.convert(NSPoint(x: table.rect(ofColumn: 1).minX + 10, y: table.rect(ofRow: 0).midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            _ = installer.handle(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(KeyWindowFocus.shared.browser === other)
        #expect(other.selection.map(\.lastPathComponent) == ["a.txt"])
    }

    @Test func copyingNothingKeepsTheClipboard() {
        let browser = BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false)
        let before = SharedClipboard.urls
        defer { SharedClipboard.urls = before }
        SharedClipboard.urls = [URL(fileURLWithPath: "/usr")]
        browser.selection = []
        browser.copySelection()
        browser.cutSelection()
        #expect(SharedClipboard.urls == [URL(fileURLWithPath: "/usr")])
    }
}
