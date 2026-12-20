import Foundation
import Testing
@testable import NuFinder

@MainActor
struct TrashAdminDeleteTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "tad-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Un archivo bloqueado (`uchg`) dentro de una carpeta de solo lectura no se borraba; ahora sí, sin permisos.
    @Test func lockedAndReadOnlyItemsAreDeletedWithoutAdmin() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appending(path: "objetos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "24")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: (any Error).self) { try FileManager.default.removeItem(at: folder) }
        try TrashAdminDelete.unlockAndRemove(folder)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    /// Lo que ni así se borra va al administrador en una sola llamada (sustituida: nunca sudo en pruebas).
    @Test func stuckItemsGoToAdminInOneCall() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = BrowserModel(initialURL: dir, restoresSession: false)
        final class Box: @unchecked Sendable { var calls: [[URL]] = [] }
        let box = Box()
        let error = await LiveDelete.run([dir.appending(path: "x1"), dir.appending(path: "x2")], models: [model],
            remove: { _ in throw CocoaError(.fileWriteNoPermission) },
            asAdmin: { urls in box.calls.append(urls); return nil }, force: true)
        #expect(box.calls.count == 1 && box.calls.first?.count == 2, "un solo permiso para todo")
        #expect(error == nil)
    }

    /// El ayudante se niega a borrar fuera de la Papelera (como usuario, sin sudo, solo en carpetas temporales).
    @Test func helperRefusesOutsideTheTrash() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appending(path: "helper.sh"), victim = dir.appending(path: "victima.txt")
        try TrashAdminDelete.helperScript.write(to: script, atomically: true, encoding: .utf8)
        try "x".write(to: victim, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: dir.appending(path: ".Trash"), withIntermediateDirectories: true)
        for target in [victim.path, dir.appending(path: ".Trash/../victima.txt").path] {
            let p = try Process.run(URL(filePath: "/bin/sh"), arguments: [script.path, NSUserName(), target])
            p.waitUntilExit()
            #expect(p.terminationStatus != 0, "rechaza \(target)")
        }
        #expect(FileManager.default.fileExists(atPath: victim.path))
    }

    @Test func sudoRuleAllowsOnlyTheHelper() throws {
        let rule = AdminAuthorization.sudoersRule(user: "alguien")
        #expect(rule.contains("\(TrashAdminDelete.helperPath) *"))
        #expect(!rule.contains("/bin/rm -rf"))
        #expect(AdminAuthorization.installRuleScript().hasPrefix(TrashAdminDelete.installHelperScript()))
        #expect(DefaultSettings.mine[TrashAdminDelete.key] as? Bool == true)
    }
}
