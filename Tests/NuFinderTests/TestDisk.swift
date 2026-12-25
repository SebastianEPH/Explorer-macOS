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

    /// Ejecuta una herramienta; si no responde en 30 s, la corta (la prueba falla en vez de colgarse).
    /// Con SIGKILL: un `hdiutil` colgado no hace caso de «terminar».
    @discardableResult
    static func tool(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        let killer = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        return process.terminationStatus
    }

    /// Un disco pequeño (5 MB), oculto en la barra lateral, solo mientras dura `body`.
    @MainActor static func withSmallDisk(_ body: @MainActor (URL) async throws -> Void) async throws {
        let turn = try await turn()
        defer { turn.release() }
        let name = "ExplorerLleno\(Int.random(in: 1000...9999))", volume = URL(fileURLWithPath: "/Volumes/\(name)")
        let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).dmg")
        defer {
            if MountedDisks.isMounted(volume) { tool("/usr/bin/hdiutil", ["detach", "-quiet", "-force", volume.path]) }
            try? FileManager.default.removeItem(at: image)
        }
        try #require(tool("/usr/bin/hdiutil", ["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", name, image.path]) == 0)
        try #require(tool("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", image.path]) == 0)
        try #require(MountedDisks.isMounted(volume))
        try await body(volume)
    }
}
