import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers

/// Fork: tipo real de los archivos sin extensión, mirando su contenido.
///
/// macOS solo mira la extensión y, si no hay, el permiso de ejecución. En discos exFAT/FAT/NTFS
/// todos los archivos llevan ese permiso, así que una foto sin «.jpg» salía como «Ejecutable Unix»
/// y el doble clic la mandaba a Terminal. Aquí se leen los primeros bytes. Apagado = original.
enum FileContentType {
    static let key = "files.detectContent"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    enum Content: Equatable, Sendable {
        case known(UTType)
        /// Programa de Mac o guion con «#!» y permiso de ejecución.
        case program
        case unknown
    }

    // MARK: Reconocer

    /// Función pura: qué es según sus primeros bytes.
    static func identify(_ data: Data, executable: Bool) -> Content {
        let b = [UInt8](data)
        func has(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
            b.count >= offset + bytes.count && Array(b[offset..<offset + bytes.count]) == bytes
        }
        func text(_ string: String, at offset: Int = 0) -> Bool { has(Array(string.utf8), at: offset) }
        func ext(_ name: String) -> Content { UTType(filenameExtension: name).map(Content.known) ?? .unknown }

        if b.isEmpty { return .known(.plainText) }
        // Programas de Mac. «CAFEBABE» también es una clase de Java: ahí el número que sigue es grande.
        if has([0xCF, 0xFA, 0xED, 0xFE]) || has([0xCE, 0xFA, 0xED, 0xFE]) { return .program }
        if has([0xCA, 0xFE, 0xBA, 0xBE]), b.count >= 8, b[4] == 0, b[5] == 0, b[6] == 0, b[7] < 30 { return .program }
        if text("#!") { return executable ? .program : .known(.plainText) }

        if has([0xFF, 0xD8, 0xFF]) { return .known(.jpeg) }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .known(.png) }
        if text("GIF8") { return .known(.gif) }
        if has([0x49, 0x49, 0x2A, 0x00]) || has([0x4D, 0x4D, 0x00, 0x2A]) { return .known(.tiff) }
        if text("BM"), has([0, 0, 0, 0], at: 6) { return .known(.bmp) }
        if text("RIFF") {
            if text("WEBP", at: 8) { return .known(.webP) }
            if text("WAVE", at: 8) { return .known(.wav) }
            if text("AVI ", at: 8) { return .known(.avi) }
        }
        if text("ftyp", at: 4), b.count >= 12 {
            switch String(decoding: b[8..<12], as: UTF8.self) {
            case "heic", "heix", "hevc", "mif1", "msf1": return .known(.heic)
            case "avif", "avis": return ext("avif")
            case "qt  ": return .known(.quickTimeMovie)
            case "M4A ", "M4B ": return .known(.mpeg4Audio)
            default: return .known(.mpeg4Movie)
            }
        }
        if has([0x1A, 0x45, 0xDF, 0xA3]) { return ext("mkv") }
        if text("ID3") || has([0xFF, 0xFB]) || has([0xFF, 0xF3]) { return .known(.mp3) }
        if text("fLaC") { return ext("flac") }
        if text("%PDF") { return .known(.pdf) }
        if text("{\\rtf") { return .known(.rtf) }
        if has([0x50, 0x4B, 0x03, 0x04]) {
            // Los documentos de Office son zip por dentro.
            if data.range(of: Data("word/".utf8)) != nil { return ext("docx") }
            if data.range(of: Data("xl/".utf8)) != nil { return ext("xlsx") }
            if data.range(of: Data("ppt/".utf8)) != nil { return ext("pptx") }
            return data.range(of: Data("[Content_Types].xml".utf8)) != nil ? .unknown : .known(.zip)
        }
        if text("Rar!") { return ext("rar") }
        if has([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return ext("7z") }
        if has([0x1F, 0x8B]) { return .known(.gzip) }
        return isText(b) ? .known(.plainText) : .unknown
    }

    /// UTF-8 sin bytes de control (el último carácter puede haber quedado cortado).
    private static func isText(_ bytes: [UInt8]) -> Bool {
        if bytes.contains(where: { $0 < 0x20 && ![0x09, 0x0A, 0x0C, 0x0D, 0x1B].contains($0) }) { return false }
        return (0...min(3, bytes.count - 1)).contains { String(bytes: bytes.dropLast($0), encoding: .utf8) != nil }
    }

    /// Lo que macOS no supo: sin extensión y marcado como ejecutable o sin tipo.
    /// («Makefile» y otros nombres que macOS sí conoce se quedan como están).
    private static func macOSType(_ url: URL) -> UTType? {
        guard url.pathExtension.isEmpty,
              let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
              [UTType.unixExecutable, .data, .item].contains(type) else { return nil }
        return type
    }

    /// Lee los primeros 4 KB. nil = no es un archivo normal, no se puede leer o está solo en la nube
    /// (leerlo lo descargaría).
    static func read(_ url: URL) -> Content? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096) ?? Data() else { return nil }
        return identify(data, executable: info.st_mode & S_IXUSR != 0)
    }

    /// Tipo reconocido de un archivo sin extensión (nil = lo que diga macOS).
    static func recognized(_ url: URL) -> UTType? {
        guard isOn, macOSType(url) != nil, case .known(let type)? = read(url) else { return nil }
        return type
    }

    /// Tipo para la lista: el reconocido y, si no se reconoce pero macOS lo llama ejecutable, «Archivo».
    static func listingType(_ url: URL) -> UTType? {
        guard isOn, let system = macOSType(url) else { return nil }
        switch read(url) {
        case .known(let type)?: return type
        case .unknown?: return system == .unixExecutable ? .data : nil
        case .program?, nil: return nil
        }
    }

    static func kindName(_ type: UTType) -> String {
        guard type != .data, let name = type.localizedDescription else { return String(localized: "File") }
        return name.prefix(1).uppercased() + name.dropFirst() // como en el resto de la columna «Tipo»
    }

    // MARK: Abrir

    /// Abre `file` con `app`. Sustituible en pruebas.
    nonisolated(unsafe) static var launcher: @MainActor (URL, URL) -> Void = { file, app in
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor in
                let alert = NSAlert()
                alert.messageText = message
                alert.runModal()
            }
        }
    }

    /// Pregunta con qué abrirlo (nil = cancelar). Sustituible en pruebas.
    nonisolated(unsafe) static var chooser: @MainActor (URL, Bool) -> URL? = { OpenWithPrompt.run($0, isProgram: $1) }

    /// true si se ocupó; false = sigue el camino original.
    @MainActor
    static func open(_ item: FileItem) -> Bool {
        let url = item.url.resolvingSymlinksInPath()
        guard isOn, macOSType(url) != nil, let content = read(url) else { return false }
        if case .known(let type) = content, let app = NSWorkspace.shared.urlForApplication(toOpen: type) {
            if type.conforms(to: .image) || type.conforms(to: .audiovisualContent) { clearQuarantine(url) }
            launcher(url, app)
        } else if let app = chooser(url, content == .program) {
            launcher(url, app)
        }
        return true
    }

    /// Con la marca de «descargado» y el permiso de ejecución, macOS toma la foto por un programa y
    /// ofrece tirarla a la Papelera. Solo se quita en fotos, audio y vídeo ya reconocidos.
    static func clearQuarantine(_ url: URL) {
        removexattr(url.path, "com.apple.quarantine", 0)
    }
}

extension FileItem {
    /// El mismo elemento con el tipo que dice su contenido (solo archivos sin extensión).
    func recognizingContent() -> FileItem {
        guard !isDirectory, !isSymbolicLink, let type = FileContentType.listingType(url) else { return self }
        return FileItem(url: url, name: name, isDirectory: false, isSymbolicLink: false, size: size,
                        modified: modified, created: created, kind: FileContentType.kindName(type), contentType: type)
    }
}

/// «¿Con qué quieres abrirlo?», como en Windows.
@MainActor
enum OpenWithPrompt {
    static let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    static let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")

    static func applications() -> [URL] {
        ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "app" && $0.lastPathComponent != "TextEdit.app" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func run(_ url: URL, isProgram: Bool) -> URL? {
        let alert = NSAlert()
        alert.messageText = String(localized: "How do you want to open “\(url.lastPathComponent)”?")
        alert.informativeText = isProgram
            ? String(localized: "It is a program. Run it only if you know where it comes from.")
            : String(localized: "It has no extension and its content isn’t recognized.")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        var apps = [textEdit] + applications()
        if isProgram { apps.insert(terminal, at: 1) }
        for app in apps {
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            let item = NSMenuItem(title: app == terminal ? String(localized: "Run in Terminal") : name, action: nil, keyEquivalent: "")
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            popup.menu?.addItem(item)
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, apps.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return apps[popup.indexOfSelectedItem]
    }
}

/// Ajustes → Archivos → Abrir y borrar.
struct FileContentToggle: View {
    @AppStorage(FileContentType.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Recognize files without an extension", systemImage: "doc.text.magnifyingglass")
            Text("Looks at the content: a photo without “.jpg” is shown and opened as a photo. If it isn’t recognized or it is a program, asks what to open it with. Off: macOS decides, and on external disks they appear as executables that open in Terminal, as before. Applies when the folder is read again.")
        }
        .onChange(of: on) { IconCache.clear() }
        SettingsPreviewBox(title: "Preview: a photo named “IMG_2025”") {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(for: on ? .jpeg : .unixExecutable))
                    .resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "IMG_2025").font(.callout)
                    Text(verbatim: (on ? UTType.jpeg : .unixExecutable).localizedDescription ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Image(nsImage: NSWorkspace.shared.icon(forFile: on ? "/System/Applications/Preview.app" : OpenWithPrompt.terminal.path))
                    .resizable().frame(width: 32, height: 32)
            }
        }
    }
}
