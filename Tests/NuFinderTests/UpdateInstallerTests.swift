import AppKit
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

    @Test func replacesTheOldAppAndCleansUp() throws {
        let (root, apps, work) = try scene()
        defer { try? fm.removeItem(at: root) }
        let old = apps.appendingPathComponent("Explorer.app"), new = work.appendingPathComponent("Explorer.app")
        try app("vieja", old); try app("nueva", new)
        let aside = try UpdateInstaller.replace(old, with: new)
        #expect(version(old) == "nueva" && version(aside) == "vieja")
        #expect(try sh(["-c", UpdateInstaller.relaunchScript, "sh", "999999", old.path, aside.path, work.path]) == 0)
        #expect(try fm.contentsOfDirectory(atPath: apps.path) == ["Explorer.app"] && !fm.fileExists(atPath: work.path))
    }

    // Si no se puede cambiar, se dice por qué y la de antes sigue ahí (antes: Explorer se cerraba y volvía la vieja sin avisar).
    @Test func aFailedUpdateKeepsTheOldAppAndSaysWhy() throws {
        let (root, apps, work) = try scene()
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: apps.path); try? fm.removeItem(at: root) }
        let old = apps.appendingPathComponent("Explorer.app"), new = work.appendingPathComponent("Explorer.app")
        try app("vieja", old)
        #expect(throws: UpdateInstaller.Problem.folder(apps.path)) { try UpdateInstaller.replace(old, with: new) } // no hay nueva
        try app("nueva", new)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: apps.path)
        #expect(throws: UpdateInstaller.Problem.folder(apps.path)) { try UpdateInstaller.replace(old, with: new) }
        #expect(version(old) == "vieja")
        #expect(try fm.contentsOfDirectory(atPath: apps.path) == ["Explorer.app"], "no deja restos")
    }

    // Lo que macOS protege da EPERM (aquí, con un archivo bloqueado): se explica qué permiso falta.
    @Test func protectedAppAsksForThePermission() throws {
        let (root, apps, work) = try scene()
        let old = apps.appendingPathComponent("Explorer.app"), new = work.appendingPathComponent("Explorer.app")
        defer { chflags(old.path, 0); try? fm.removeItem(at: root) }
        try app("vieja", old); try app("nueva", new)
        chflags(old.path, UInt32(UF_IMMUTABLE))
        #expect(throws: UpdateInstaller.Problem.blockedByMacOS) { try UpdateInstaller.replace(old, with: new) }
        #expect(version(old) == "vieja")
        #expect(try fm.contentsOfDirectory(atPath: apps.path) == ["Explorer.app"])
    }

    @Test func progressAndLocation() {
        #expect(UpdateService.fraction(received: 5, size: 20) == 0.25)
        #expect(UpdateService.fraction(received: 50, size: 20) == 1 && UpdateService.fraction(received: 5, size: 0) == nil)
        let app = URL(fileURLWithPath: "/Applications/Explorer.app")
        #expect(UpdateInstaller.realLocation(of: app) == app)
    }

    // La ventana dice qué versión hay y cuál viene, y crece y encoge con lo que enseña.
    @Test @MainActor func windowShowsProgress() async throws {
        _ = NSApplication.shared
        let updates = UpdateService.shared
        defer { updates.state = .idle; updates.update = nil }
        updates.update = .init(version: "9.8.7", url: URL(fileURLWithPath: "/x"), size: 40_000_000)
        updates.received = 26_000_000
        UpdateWindow.show()
        let window = try #require(NSApp.windows.first { $0.identifier?.rawValue == "explorer.update" })
        defer { window.close() }
        for (index, state) in [UpdateService.State.available, .downloading, .failed(UpdateInstaller.Problem.blockedByMacOS.localizedDescription)].enumerated() {
            updates.state = state; updates.needsPermission = index == 2
            try await Task.sleep(for: .milliseconds(600))
            let view = try #require(window.contentView)
            #expect(view.fittingSize.height > 100 && abs(view.frame.height - view.fittingSize.height) < 2)
            if let folder = ProcessInfo.processInfo.environment["CAPTURAS"], let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/actualizar-\(index).png"))
            }
        }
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
        func signed(_ version: String, local: Bool = true, with another: URL? = nil) throws -> URL {
            var parts = parts
            if let another {
                #expect(try sh(["-c", "sh '\(project.path)/Scripts/local_signing.sh' '\(another.path)' > '\(another.path).txt'"]) == 0)
                parts = try String(contentsOfFile: another.path + ".txt", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "|").map(String.init)
            }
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
        // Instalada con otra firma y la nueva es la publicada: se puede poner, avisando. Con cualquier otra, no.
        let published = parts[0].lowercased()
        #expect(UpdateInstaller.trust(two, current: one, published: published) == .trusted)
        #expect(UpdateInstaller.trust(two, current: other, published: published) != .rejected)
        let own = try signed("4", with: root.appendingPathComponent("firma2"))
        #expect(UpdateInstaller.trust(two, current: own, published: published) == .otherCertificate)
        #expect(UpdateInstaller.trust(own, current: one, published: published) == .rejected)
    }

    // Lo pedido falla y la regla se instala bien: el resultado tiene que ser el fallo.
    @Test func administratorErrorsAreNotHidden() throws {
        #expect(try sh(["-c", AdminAuthorization.combined("exit 7", thenInstalling: "true")]) == 7)
        #expect(try sh(["-c", AdminAuthorization.combined("true", thenInstalling: "false")]) == 0)
        #expect(try sh(["-c", AdminAuthorization.combined("$SUDO true; true", thenInstalling: "exit 3")]) == 0)
    }
}
