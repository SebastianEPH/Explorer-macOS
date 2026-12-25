import Foundation
import Testing
@testable import NuFinder

/// Actualizar Explorer y permisos de administrador: los guiones de verdad, con carpetas temporales.
struct UpdateInstallerTests {
    private let fm = FileManager.default

    private func sh(_ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        process.environment = ["OPEN": "/usr/bin/true", "PATH": "/usr/bin:/bin"] // no abrir nada
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        return process.terminationStatus
    }

    private func app(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url.appendingPathComponent("v"))
    }
    private func version(_ url: URL) -> String? { try? String(contentsOf: url.appendingPathComponent("v"), encoding: .utf8) }

    private func scene() throws -> (root: URL, apps: URL, work: URL) {
        let root = fm.temporaryDirectory.appendingPathComponent("Actualizar-\(UUID().uuidString)")
        let apps = root.appendingPathComponent("Aplicaciones"), work = root.appendingPathComponent("trabajo")
        for url in [apps, work] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        return (root, apps, work)
    }

    @Test func replacesTheOldApp() throws {
        let (root, apps, work) = try scene()
        defer { try? fm.removeItem(at: root) }
        let old = apps.appendingPathComponent("Explorer.app"), new = work.appendingPathComponent("Explorer.app")
        try app("vieja", old); try app("nueva", new)
        #expect(try sh(["-c", UpdateInstaller.script, "sh", new.path, old.path, work.path, old.path, "999999"]) == 0)
        #expect(version(old) == "nueva" && !fm.fileExists(atPath: work.path))
    }

    // La app se llamaba de otra forma: queda solo la nueva.
    @Test func replacesAnAppWithAnotherName() throws {
        let (root, apps, work) = try scene()
        defer { try? fm.removeItem(at: root) }
        let old = apps.appendingPathComponent("Freeloader.app"), new = work.appendingPathComponent("Explorer.app")
        try app("vieja", old); try app("nueva", new)
        #expect(try sh(["-c", UpdateInstaller.script, "sh", new.path, apps.appendingPathComponent("Explorer.app").path, work.path, old.path, "999999"]) == 0)
        #expect(try fm.contentsOfDirectory(atPath: apps.path) == ["Explorer.app"])
    }

    // Si la nueva no se puede poner en su sitio, la de antes sigue ahí (antes te quedabas sin Explorer).
    @Test func aFailedUpdateKeepsTheOldApp() throws {
        let (root, apps, work) = try scene()
        defer { try? fm.removeItem(at: root) }
        let old = apps.appendingPathComponent("Explorer.app")
        try app("vieja", old)
        #expect(try sh(["-c", UpdateInstaller.script, "sh", work.appendingPathComponent("no-existe.app").path, old.path, work.path, old.path, "999999"]) != 0)
        #expect(version(old) == "vieja")
    }

    // Una app sin firmar, tocada después de firmar o que no es Explorer no se instala.
    @Test func onlyTheSameIntactAppIsTrusted() throws {
        let (root, apps, _) = try scene()
        defer { try? fm.removeItem(at: root) }
        func signed(_ name: String, id: String, sign: Bool = true) throws -> URL {
            let url = apps.appendingPathComponent("\(name).app"), macos = url.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macos.appendingPathComponent("x"))
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
            #expect(try sh(["-c", "/usr/bin/codesign \(sign ? "--force --sign -" : "--remove-signature") '\(url.path)'"]) == 0)
            return url
        }
        let current = try signed("actual", id: "a.b"), same = try signed("nueva", id: "a.b")
        #expect(UpdateInstaller.isTrusted(same, current: current))
        #expect(!UpdateInstaller.isTrusted(try signed("otra", id: "c.d"), current: current))
        #expect(!UpdateInstaller.isTrusted(try signed("sin", id: "a.b", sign: false), current: current))
        try Data("cambiado".utf8).write(to: same.appendingPathComponent("Contents/Info.plist"))
        #expect(!UpdateInstaller.isTrusted(same, current: current))
    }

    // El certificado propio de este Mac: dos versiones son «la misma app» para macOS (los permisos se dan una vez),
    // una firmada de otra forma no, y el guion no toca los llaveros de la persona.
    @Test func thisMacsCertificateKeepsTheIdentity() throws {
        let (root, apps, _) = try scene()
        defer { try? fm.removeItem(at: root) }
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("firma"), result = root.appendingPathComponent("salida"), lists = root.appendingPathComponent("listas")
        #expect(try sh(["-c", "security list-keychains > '\(lists.path)1' && sh '\(project.path)/Scripts/local_signing.sh' '\(folder.path)' > '\(result.path)' && sh '\(project.path)/Scripts/local_signing.sh' '\(folder.path)' | cmp - '\(result.path)' && security list-keychains | cmp - '\(lists.path)1'"]) == 0, "la segunda vez reutiliza el mismo")
        let parts = try String(contentsOf: result, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|").map(String.init)
        #expect(parts.count == 2 && parts[0].count == 40)
        for name in ["firma.keychain-db", ".clave"] {
            #expect(try fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.posixPermissions] as? Int == 0o600)
        }
        func signed(_ version: String, local: Bool = true) throws -> URL {
            let url = apps.appendingPathComponent("\(version).app"), macos = url.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macos.appendingPathComponent("x"))
            let info: [String: Any] = ["CFBundleIdentifier": "a.b", "CFBundleExecutable": "x", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
            let how = local ? "--keychain '\(parts[1])' --sign \(parts[0])" : "--sign -"
            #expect(try sh(["-c", "/usr/bin/codesign --force \(how) '\(url.path)'"]) == 0)
            return url
        }
        let one = try signed("1"), two = try signed("2"), other = try signed("3", local: false)
        #expect(UpdateInstaller.isTrusted(two, current: one))
        #expect(!UpdateInstaller.isTrusted(other, current: one), "la descargada, con otra firma, no se pone encima")
        #expect(UpdateInstaller.isSignedOnThisMac(one) && !UpdateInstaller.isSignedOnThisMac(other))
    }

    // Lo pedido falla y la regla se instala bien: el resultado tiene que ser el fallo.
    @Test func administratorErrorsAreNotHidden() throws {
        #expect(try sh(["-c", AdminAuthorization.combined("exit 7", thenInstalling: "true")]) == 7)
        #expect(try sh(["-c", AdminAuthorization.combined("true", thenInstalling: "false")]) == 0)
        #expect(try sh(["-c", AdminAuthorization.combined("$SUDO true; true", thenInstalling: "exit 3")]) == 0)
    }
}
