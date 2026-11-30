import Foundation
import Testing
@testable import NuFinder

/// Descomprimir zips «raros» (entrada «/» de compresores de Windows) y más formatos.
/// Los archivos se crean en carpetas temporales; nunca se tocan carpetas del usuario.
@Suite(.serialized) @MainActor
struct ArchiveFormatsTests {
    static func tempFolder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ArchiveFormats-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Zip sin comprimir escrito a mano, con las entradas tal cual (p. ej. «/» como hace WinRAR/7-Zip a veces).
    static func writeZip(_ entries: [(String, String)], to url: URL) throws {
        func crc32(_ data: [UInt8]) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
            }
            return ~crc
        }
        var out: [UInt8] = [], central: [UInt8] = []
        func le16(_ v: Int, _ a: inout [UInt8]) { a += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: UInt32, _ a: inout [UInt8]) { for i in 0..<4 { a.append(UInt8((v >> (8 * UInt32(i))) & 0xFF)) } }
        for (name, content) in entries {
            let nameBytes = Array(name.utf8), data = Array(content.utf8), crc = crc32(data)
            let offset = UInt32(out.count)
            le32(0x0403_4B50, &out); le16(20, &out); le16(0, &out); le16(0, &out); le16(0, &out); le16(0x5B7A, &out)
            le32(crc, &out); le32(UInt32(data.count), &out); le32(UInt32(data.count), &out)
            le16(nameBytes.count, &out); le16(0, &out); out += nameBytes; out += data
            le32(0x0201_4B50, &central); le16(20, &central); le16(20, &central); le16(0, &central); le16(0, &central)
            le16(0, &central); le16(0x5B7A, &central); le32(crc, &central)
            le32(UInt32(data.count), &central); le32(UInt32(data.count), &central)
            le16(nameBytes.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(name.hasSuffix("/") ? 0x10 : 0, &central); le32(offset, &central); central += nameBytes
        }
        let start = UInt32(out.count)
        out += central
        le32(0x0605_4B50, &out); le16(0, &out); le16(0, &out); le16(entries.count, &out); le16(entries.count, &out)
        le32(UInt32(central.count), &out); le32(start, &out); le16(0, &out)
        try Data(out).write(to: url)
    }

    /// Crea un archivo con el `tar` del sistema (libarchive) en el formato pedido (7zip, iso9660…).
    static func makeArchive(format: String, at url: URL, from folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["--format=\(format)", "-cf", url.path, "-C", folder.path, "."]
        try process.run(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    static func withSetting<T>(_ on: Bool, _ body: () async throws -> T) async rethrows -> T {
        let saved = UserDefaults.standard.object(forKey: ArchiveFormats.key)
        UserDefaults.standard.set(on, forKey: ArchiveFormats.key)
        defer { UserDefaults.standard.set(saved, forKey: ArchiveFormats.key) }
        return try await body()
    }

    // Unitaria: qué entradas se aceptan, nombres de carpeta, apagado por defecto y encendido en los míos.
    @Test func unsafeEntriesAndDefaults() async {
        #expect(!ArchiveFormats.isUnsafeEntry("/"), "la entrada «/» de Windows no es peligrosa")
        #expect(!ArchiveFormats.isUnsafeEntry("/carpeta/a.txt"))
        #expect(!ArchiveFormats.isUnsafeEntry("./a.txt"))
        #expect(!ArchiveFormats.isUnsafeEntry("a..b/c..txt"))
        #expect(ArchiveFormats.isUnsafeEntry("../fuera.txt"))
        #expect(ArchiveFormats.isUnsafeEntry("a/../../fuera.txt"))
        #expect(ArchiveFormats.isUnsafeEntry("a\\..\\fuera.txt"))
        #expect(!UserDefaults(suiteName: "AF.\(UUID().uuidString)")!.bool(forKey: ArchiveFormats.key))
        #expect(DefaultSettings.mine[ArchiveFormats.key] as? Bool == true)
        await Self.withSetting(false) {
            #expect(!ArchiveService.isArchive(URL(fileURLWithPath: "/x/a.rar")), "apagado = original")
            #expect(ArchiveFormats.folderName(for: URL(fileURLWithPath: "/x/a.tar.gz")) == "a.tar")
        }
        await Self.withSetting(true) {
            for ext in ["rar", "7z", "iso", "zst", "RAR", "cab"] {
                #expect(ArchiveService.isArchive(URL(fileURLWithPath: "/x/a.\(ext)")), "\(ext)")
            }
            #expect(!ArchiveService.isArchive(URL(fileURLWithPath: "/x/a.txt")))
            #expect(ArchiveFormats.folderName(for: URL(fileURLWithPath: "/x/a.tar.gz")) == "a")
            #expect(ArchiveFormats.folderName(for: URL(fileURLWithPath: "/x/CONTROL.zip")) == "CONTROL")
        }
    }

    // Reproduce el fallo: zip con entrada «/» (como «CONTROL DE PROYECTORES.zip»). Sin el arreglo daba error.
    @Test func zipWithRootEntryExtracts() throws {
        let dir = try Self.tempFolder("root")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("CONTROL DE PROYECTORES.zip")
        try Self.writeZip([("/", ""), ("Control/", ""), ("Control/nota.txt", "hola")], to: zip)
        let out = dir.appendingPathComponent("salida")
        try ArchiveService.extract(zip, to: out)
        #expect((try? String(contentsOf: out.appendingPathComponent("Control/nota.txt"), encoding: .utf8)) == "hola")
    }

    // Seguridad: «..» sigue rechazado y no deja nada a medias.
    @Test func zipThatEscapesIsRejected() throws {
        let dir = try Self.tempFolder("escape")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zip = dir.appendingPathComponent("malo.zip")
        try Self.writeZip([("../fuera.txt", "x")], to: zip)
        let out = dir.appendingPathComponent("salida")
        #expect(throws: (any Error).self) { try ArchiveService.extract(zip, to: out) }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("fuera.txt").path))
        #expect(!FileManager.default.fileExists(atPath: out.path))
    }

    // Más formatos: 7z e ISO con la opción encendida; un .gz de un solo archivo.
    @Test func moreFormatsExtract() async throws {
        try await Self.withSetting(true) {
            let dir = try Self.tempFolder("formats")
            defer { try? FileManager.default.removeItem(at: dir) }
            let source = dir.appendingPathComponent("origen")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try "siete".write(to: source.appendingPathComponent("dentro.txt"), atomically: true, encoding: .utf8)
            for (format, ext) in [("7zip", "7z"), ("iso9660", "iso"), ("xar", "xar")] {
                let archive = dir.appendingPathComponent("prueba.\(ext)")
                try Self.makeArchive(format: format, at: archive, from: source)
                let out = dir.appendingPathComponent("out-\(ext)")
                try ArchiveService.extract(archive, to: out)
                let text = try? String(contentsOf: out.appendingPathComponent("dentro.txt"), encoding: .utf8)
                #expect(text == "siete", "\(ext)")
            }
            // .gz de un solo archivo
            let plain = dir.appendingPathComponent("nota.txt")
            try "gz".write(to: plain, atomically: true, encoding: .utf8)
            let gzip = Process()
            gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gzip.arguments = ["-k", plain.path]
            try gzip.run(); gzip.waitUntilExit()
            let out = dir.appendingPathComponent("out-gz")
            try ArchiveService.extract(dir.appendingPathComponent("nota.txt.gz"), to: out)
            #expect((try? String(contentsOf: out.appendingPathComponent("nota.txt"), encoding: .utf8)) == "gz")
        }
    }

    // Flujo: carpeta con el zip raro → seleccionarlo → «Extraer aquí» → aparece la carpeta, sin error.
    @Test func extractHereFlowWithWindowsZip() async throws {
        let dir = try Self.tempFolder("flow")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.writeZip([("/", ""), ("Proyector/", ""), ("Proyector/a.txt", "a")],
                          to: dir.appendingPathComponent("CONTROL DE PROYECTORES.zip"))
        let browser = BrowserModel(initialURL: dir, restoresSession: false,
                                   defaults: UserDefaults(suiteName: "AF.\(UUID().uuidString)")!)
        for _ in 0..<40 where browser.items.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let zip = try #require(browser.items.first { $0.name.hasSuffix(".zip") }).url
        browser.selection = [zip]
        browser.extractSelectedArchives()
        for _ in 0..<50 where browser.detailTitle != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(browser.errorMessage == nil, "\(browser.errorMessage ?? "")")
        let folder = dir.appendingPathComponent("CONTROL DE PROYECTORES")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Proyector/a.txt").path))
    }
}
