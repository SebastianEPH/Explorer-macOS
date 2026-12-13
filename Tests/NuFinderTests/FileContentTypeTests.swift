import AppKit
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import NuFinder

/// Archivos sin extensión: tipo según su contenido. Nunca se abre una app de verdad.
@Suite(.serialized) @MainActor
struct FileContentTypeTests {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Como en un disco exFAT: todo con permiso de ejecución.
    @discardableResult
    private func file(_ name: String, _ data: Data, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    private func jpeg() throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(rep.representation(using: .jpeg, properties: [:]))
    }

    private func with(_ on: Bool, _ body: @MainActor () async throws -> Void) async throws {
        let was = UserDefaults.standard.object(forKey: FileContentType.key)
        UserDefaults.standard.set(on, forKey: FileContentType.key)
        defer { UserDefaults.standard.set(was, forKey: FileContentType.key) }
        try await body()
    }

    // Unitaria: firmas.
    @Test func identifiesContent() throws {
        func id(_ bytes: [UInt8], x: Bool = true) -> FileContentType.Content { FileContentType.identify(Data(bytes), executable: x) }
        func id(_ text: String, x: Bool = true) -> FileContentType.Content { id(Array(text.utf8), x: x) }
        #expect(FileContentType.identify(try jpeg(), executable: true) == .known(.jpeg))
        #expect(id("%PDF-1.7") == .known(.pdf))
        #expect(id([0, 0, 0, 0x18] + Array("ftypisom".utf8)) == .known(.mpeg4Movie))
        #expect(id([0, 0, 0, 0x18] + Array("ftypheic".utf8)) == .known(.heic))
        #expect(id([0x50, 0x4B, 3, 4, 0, 0]) == .known(.zip))
        #expect(id([0x50, 0x4B, 3, 4] + Array("word/document.xml".utf8)) == .known(try #require(UTType(filenameExtension: "docx"))))
        #expect(id("hola, ¿qué tal?\n") == .known(.plainText))
        #expect(id(Array("año".utf8.dropLast(2))) == .known(.plainText), "carácter cortado al final")
        #expect(id([]) == .known(.plainText))
        #expect(id("#!/bin/sh\n") == .program)
        #expect(id("#!/bin/sh\n", x: false) == .known(.plainText))
        #expect(id([0xCF, 0xFA, 0xED, 0xFE, 1]) == .program)
        #expect(id([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2]) == .program)
        #expect(id([0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 0x41]) != .program, "clase de Java")
        #expect(id([1, 0, 2, 0, 0xFF]) == .unknown)
        #expect(FileContentType.kindName(.jpeg).first?.isUppercase == true)
        #expect(!UserDefaults(suiteName: "FC.\(UUID().uuidString)")!.bool(forKey: FileContentType.key))
        #expect(DefaultSettings.mine[FileContentType.key] as? Bool == true)
    }

    // Unitaria: la lista, con las dos lecturas (normal y rápida de más de 200), y apagado = original.
    @Test func listingShowsTheRealType() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try file("IMG_2025", try jpeg(), in: root)
        let odd = try file("raro", Data([1, 0, 2, 0, 0xFF]), in: root)
        let tool = try file("programa", Data("#!/bin/sh\n".utf8), in: root)
        let executable = try #require(try tool.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription)
        try await with(true) {
            for items in [[photo, odd, tool].compactMap(FileItem.load),
                          FastDirectoryLoader.items(Array(repeating: [photo, odd, tool], count: 80).flatMap { $0 })] {
                #expect(items[0].contentType == .jpeg && items[0].isImage)
                #expect(items[0].kind == FileContentType.kindName(.jpeg))
                #expect(items[1].contentType == .data && items[1].kind != executable)
                #expect(items[2].contentType == nil && items[2].kind == executable)
            }
            #expect(!FileActionService.openWithApplications(for: photo).contains(OpenWithPrompt.terminal))
            #expect(await ThumbnailService.shared.thumbnail(for: photo, size: .init(width: 40, height: 40), scale: 1) != nil)
        }
        try await with(false) {
            let item = FileItem.load(photo)
            #expect(item?.contentType == nil && item?.kind == executable && item?.isImage == false)
        }
    }

    // Flujo: ventana real → la foto sale como foto → doble clic → app de imágenes, nunca Terminal;
    // programa o desconocido → pregunta; cancelar no abre nada; apagado → camino original.
    @Test func openFlowInAWindow() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try file("IMG_2025", try jpeg(), in: root)
        try file("programa", Data("#!/bin/sh\n".utf8), in: root)
        try file("raro", Data([1, 0, 2, 0, 0xFF]), in: root)
        setxattr(photo.path, "com.apple.quarantine", "0081;0;x;", 9, 0, 0)

        let oldLauncher = FileContentType.launcher, oldChooser = FileContentType.chooser
        defer { FileContentType.launcher = oldLauncher; FileContentType.chooser = oldChooser }
        var opened: [(String, URL)] = [], asked: [(String, Bool)] = [], answer: URL?
        FileContentType.launcher = { opened.append(($0.lastPathComponent, $1)) }
        FileContentType.chooser = { asked.append(($0.lastPathComponent, $1)); return answer }

        try await with(true) {
            let browser = BrowserModel(initialURL: root, restoresSession: false)
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: FileListView().environmentObject(browser))
            window.orderFront(nil)
            defer { window.close() }
            browser.reload()
            for _ in 0..<100 where browser.items.count < 3 { try await Task.sleep(for: .milliseconds(50)) }
            @MainActor func item(_ name: String) throws -> FileItem {
                let found = browser.items.first { $0.name == name }
                return try #require(found)
            }

            #expect(try item("IMG_2025").kind == FileContentType.kindName(.jpeg))
            browser.open(try item("IMG_2025"))
            #expect(opened.count == 1 && opened[0].1 == NSWorkspace.shared.urlForApplication(toOpen: UTType.jpeg))
            #expect(getxattr(photo.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "la protección de macOS no se quita nunca")
            #expect(asked.isEmpty)

            browser.open(try item("programa"))
            browser.open(try item("raro"))
            #expect(asked.map(\.0) == ["programa", "raro"] && asked.map(\.1) == [true, false])
            #expect(opened.count == 1, "cancelar no abre nada")
            answer = OpenWithPrompt.textEdit
            browser.open(try item("raro"))
            #expect(opened.count == 2 && opened[1].1 == OpenWithPrompt.textEdit)
        }
        let item = try #require(FileItem.load(photo))
        try await with(false) { #expect(!FileContentType.open(item)) }
    }
}
