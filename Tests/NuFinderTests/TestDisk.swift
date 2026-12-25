import Foundation
import Testing
@testable import NuFinder

/// Discos de prueba (imágenes montadas de verdad). De uno en uno en todo el Mac: con varias suites a la vez
/// `hdiutil` se quedaba colgado para siempre, y un disco que aparece a mitad cambia las filas de la barra lateral.
enum TestDisk {
    /// Turno para usar discos, también entre procesos. Se suelta con `release()` (o solo, si el proceso acaba).
    final class Turn: @unchecked Sendable {
        private let descriptor: Int32
        fileprivate init(_ descriptor: Int32) { self.descriptor = descriptor }
        func release() { flock(descriptor, LOCK_UN); close(descriptor) }
    }

    static func turn() async throws -> Turn {
        let descriptor = Darwin.open(NSTemporaryDirectory() + "explorer-discos.lock", O_CREAT | O_RDWR, 0o600)
        try #require(descriptor >= 0)
        for _ in 0..<1800 { // hasta 3 minutos
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return Turn(descriptor) }
            try await Task.sleep(for: .milliseconds(100))
        }
        close(descriptor)
        throw CocoaError(.fileLocking)
    }

    /// Ejecuta una herramienta; si no responde a tiempo, la corta (la prueba falla en vez de colgarse).
    /// Con SIGKILL: un `hdiutil` colgado no hace caso de «terminar».
    @discardableResult
    static func tool(_ path: String, _ arguments: [String], limit: Double = 30) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        let killer = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        return process.terminationStatus
    }

    /// Crea una imagen de 5 MB y la monta en `/Volumes/<name>` (exFAT: nombre de 11 letras como mucho). Con `diskutil image`:
    /// el `newfs_hfs` de `hdiutil create` se quedó atascado y bloqueó todos los discos siguientes, también los de otros
    /// programas. `hdiutil` queda para los macOS que no tienen la orden nueva. Si algo no responde, se suelta y se repite.
    static func mount(_ name: String, _ image: URL, format: String = "APFS", hidden: Bool = false, readOnly: Bool = false) -> Bool {
        for modern in [true, true, false] {
            let made = modern
                ? tool("/usr/sbin/diskutil", ["image", "create", "blank", "--size", "5m", "--fs", format, "--volumeName", name, image.path], limit: 10)
                : tool("/usr/bin/hdiutil", ["create", "-quiet", "-ov", "-size", "5m", "-fs", format == "APFS" ? "HFS+" : format, "-volname", name, image.path], limit: 10)
            if made == 0 {
                _ = modern
                    ? tool("/usr/sbin/diskutil", ["image", "attach"] + (hidden ? ["--nobrowse"] : []) + (readOnly ? ["--readOnly"] : []) + [image.path], limit: 10)
                    : tool("/usr/bin/hdiutil", ["attach", "-quiet"] + (hidden ? ["-nobrowse"] : []) + (readOnly ? ["-readonly"] : []) + [image.path], limit: 10)
                if MountedDisks.isMounted(URL(fileURLWithPath: "/Volumes/\(name)")) { return true }
            }
            release(image)
            try? FileManager.default.removeItem(at: image)
        }
        return false
    }

    /// Desconecta la imagen, esté montada o a medias.
    static func release(_ image: URL) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); process.arguments = ["info", "-plist"]
        process.standardOutput = output; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        for item in info?["images"] as? [[String: Any]] ?? [] where (item["image-path"] as? String)?.hasSuffix(image.lastPathComponent) == true {
            let devices = (item["system-entities"] as? [[String: Any]] ?? []).compactMap { $0["dev-entry"] as? String }
            if let device = devices.min(by: { $0.localizedStandardCompare($1) == .orderedAscending }) { tool("/usr/bin/hdiutil", ["detach", "-quiet", "-force", device], limit: 10) }
        }
    }

    /// Un disco pequeño (5 MB), oculto en la barra lateral, solo mientras dura `body`.
    @MainActor static func withSmallDisk(_ body: @MainActor (URL) async throws -> Void) async throws {
        let turn = try await turn()
        defer { turn.release() }
        let name = "ExplorerLleno\(Int.random(in: 1000...9999))", volume = URL(fileURLWithPath: "/Volumes/\(name)")
        let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).dmg")
        defer {
            release(image)
            try? FileManager.default.removeItem(at: image)
        }
        try #require(mount(name, image, hidden: true))
        try await body(volume)
    }
}
