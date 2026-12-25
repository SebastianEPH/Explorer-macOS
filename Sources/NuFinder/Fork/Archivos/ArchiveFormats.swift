import Foundation
import SwiftUI

/// Fork: descomprimir más formatos y zips «raros».
///
/// - Arreglo (siempre): algunos compresores de Windows guardan una entrada «/» o rutas que
///   empiezan por «/». El original las rechazaba («no tiene el formato correcto») aunque
///   `ditto`/`tar` las sacan dentro de la carpeta de destino quitando la barra. Ahora solo
///   se rechaza lo que de verdad saldría de la carpeta («..»).
/// - `archive.moreFormats` (apagado = original; encendido en `DefaultSettings.mine`):
///   rar, 7z, iso, zst, lz4, cab, xar, cpio, lzh, deb… con el `tar` de macOS (libarchive);
///   `.gz`/`.bz2`/`.Z` de un solo archivo con gunzip/bunzip2/uncompress; nombre de carpeta
///   sin la doble extensión («x.tar.gz» → «x»); y si `ditto` no puede con un zip, se prueba con `tar`.
enum ArchiveFormats {
    static let key = "archive.moreFormats"

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Extensiones que lee libarchive además de las del original.
    nonisolated static let extraExtensions: Set<String> = [
        "rar", "7z", "iso", "zst", "tzst", "lz4", "lzma", "tlz", "txz", "tbz", "tbz2", "taz", "z",
        "cab", "xar", "cpio", "lzh", "lha", "deb", "ar", "jar", "cbz", "cbr", "cb7",
    ]

    /// Compresores de un solo archivo (sin tar dentro) que macOS sabe abrir.
    nonisolated static let singleFileTools: [String: String] = [
        "gz": "/usr/bin/gunzip", "bz2": "/usr/bin/bunzip2", "z": "/usr/bin/uncompress",
    ]

    nonisolated static func isExtraArchive(_ url: URL) -> Bool {
        isOn && extraExtensions.contains(url.pathExtension.lowercased())
    }

    /// Una entrada es peligrosa solo si alguna parte es «..» (con «/» o «\» como separador).
    /// «/», «/carpeta/x» o «./x» se extraen dentro del destino.
    nonisolated static func isUnsafeEntry(_ entry: String) -> Bool {
        entry.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
    }

    /// Nombre de la carpeta de destino.
    nonisolated static func folderName(for archive: URL) -> String {
        let stem = archive.deletingPathExtension()
        guard isOn, stem.pathExtension.lowercased() == "tar" else { return stem.lastPathComponent }
        return stem.deletingPathExtension().lastPathComponent
    }

    /// `true` si el `tar` del sistema no reconoce el archivo como contenedor (p. ej. «nota.txt.gz»).
    nonisolated static func isUnrecognized(_ error: Error) -> Bool {
        (error as NSError).localizedDescription.contains("Unrecognized archive format")
    }

    /// Descomprime un `.gz`/`.bz2`/`.Z` de un solo archivo dentro de `destination`.
    nonisolated static func extractSingleFile(_ archive: URL, to destination: URL) throws -> Bool {
        guard isOn, let tool = singleFileTools[archive.pathExtension.lowercased()] else { return false }
        let output = destination.appendingPathComponent(archive.deletingPathExtension().lastPathComponent)
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-c", archive.path]
        process.standardOutput = handle
        process.standardError = errors
        let job = ArchiveJob.current
        if let job { try job.launch(process) } else { try process.run() }
        process.waitUntilExit()
        try job?.finished(process)
        guard process.terminationStatus == 0 else {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "Explorer.Archive", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: message.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        return true
    }
}

struct ArchiveFormatsToggle: View {
    @AppStorage(ArchiveFormats.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Extract more archive formats", systemImage: "archivebox")
            Text("“Extract Here” also opens RAR, 7z, ISO, zst, cab, xar, cpio… and single .gz/.bz2 files; “x.tar.gz” extracts to “x”. Off: only zip, tar, gz, bz2 and xz, as before.")
        }
        SettingsPreviewBox(title: "Preview: right-click on an archive") {
            HStack(spacing: 14) {
                ForEach(["zip", "rar", "7z", "iso"], id: \.self) { ext in
                    let allowed = ext == "zip" || on
                    VStack(spacing: 4) {
                        Image(systemName: "doc.zipper").font(.title2)
                            .foregroundStyle(allowed ? Color.accentColor : Color.secondary)
                        Text(".\(ext)").font(.caption.monospaced())
                        Image(systemName: allowed ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(allowed ? Color.green : Color.secondary)
                            .font(.caption)
                    }
                    .opacity(allowed ? 1 : 0.5)
                }
            }
        }
    }
}
