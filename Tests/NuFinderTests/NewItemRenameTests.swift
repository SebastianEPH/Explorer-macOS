import AppKit
import Testing
@testable import NuFinder

/// Crear carpeta/archivo → el nombre queda ya editable con el foco: se escribe y se pulsa Intro.
@Suite(.serialized) @MainActor
struct NewItemRenameTests {
    private func spin(_ s: Double = 0.5) async throws {
        _ = NSApplication.shared
        try await Task.sleep(for: .milliseconds(Int(s * 1000)))
    }

    private func open() async throws -> (NSWindow, BrowserModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NewItem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.txt"))
        UserDefaults.standard.set(true, forKey: WindowsExplorer.newItemsInlineKey)
        let before = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        WindowService.open(at: dir)
        try await spin()
        let window = try #require(try await TestWindows.window(at: dir, excluding: before))
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        for _ in 0..<30 where browser.isLoading || browser.items.isEmpty { try await spin(0.1) }
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return (window, browser, dir)
    }

    private func typeAndEnter(_ text: String, in window: NSWindow) async throws -> Bool {
        for _ in 0..<20 {
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
                editor.selectAll(nil)
                editor.insertText(text, replacementRange: editor.selectedRange())
                editor.insertNewline(nil)
                try await spin(0.5)
                return true
            }
            try await spin(0.1)
        }
        return false
    }

    func flow(mode: FileViewMode, start: (BrowserModel) -> Void, typed: String) async throws {
        let (window, browser, dir) = try await open()
        defer { window.close() }
        browser.viewMode = mode
        try await spin(0.3)
        window.makeKeyAndOrderFront(nil)
        start(browser)
        #expect(try await typeAndEnter(typed, in: window), "el nombre nuevo no quedó editable (\(mode))")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(typed).path), "no se renombró (\(mode))")
    }

    @Test(arguments: [FileViewMode.list, .icons])
    func newFolderIsReadyToName(mode: FileViewMode) async throws {
        try await flow(mode: mode, start: { $0.showsNewFolderPrompt = true }, typed: "Mi carpeta")
    }

    @Test func newFileIsReadyToName() async throws {
        try await flow(mode: .list, start: { $0.showsNewFilePrompt = true }, typed: "notas.txt")
    }

    @Test func fileFromTemplateIsReadyToName() async throws {
        let template = try #require(TemplateService.templates.first)
        try await flow(mode: .list, start: { $0.createFile(from: template) }, typed: "desde plantilla.\(template.suggestedFilename.split(separator: ".").last ?? "txt")")
    }
}
