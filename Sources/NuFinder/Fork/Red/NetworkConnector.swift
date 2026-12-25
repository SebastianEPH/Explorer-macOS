import AppKit
import NetFS
import SwiftUI

/// Fork: «Red». Una página por protocolo (FTP, SMB…) en Ajustes → Red, cada una con
///  · Mis conexiones: los equipos a los que entras (lista + ficha con todos sus datos, Conectar).
///  · Mi servidor: este Mac compartiendo por ese protocolo (misma lista + ficha).
/// Protocolo nuevo → su página aquí con esas dos partes. Todo en `~/.explorer/red.json`
/// (`NetworkStore`); las contraseñas, cifradas, al lado (`FTPSecrets`).
enum NetworkSettings {
    static let showsMenuKey = "menu.showsNetwork"
}

// MARK: Conectar

enum NetworkConnector {
    /// SMB: monta la carpeta compartida (macOS pide lo que falte) y la abre en una pestaña.
    /// FTP: abre el explorador FTP de Explorer ya conectado.
    @MainActor
    static func connect(_ server: SavedServer, password: String, remember: Bool,
                        store: NetworkStore = .shared) async -> String? {
        switch server.kind {
        case .ftp:
            let model = FTPClientModel.shared
            model.address = server.ftpAddress
            model.password = password
            if let error = await model.connect(startPath: server.path.isEmpty ? "/" : "/" + server.path) { return error }
            FTPClientWindow.open()
        case .smb:
            do {
                let mounts = try await SMBMount.mount(server, password: password)
                if let folder = mounts.first {
                    if let browser = KeyWindowFocus.shared.windowBrowser { browser.newTab(at: folder) } else { WindowService.open(at: folder) }
                }
            } catch is CancellationError {
                return nil
            } catch { return error.localizedDescription }
        }
        store.remember(server)
        let saved = store.config.servers.first ?? server // con la clave definitiva (si ya existía, la suya)
        FTPSecrets.setPassword(remember && !server.anonymous ? password : nil, for: saved.id)
        return nil
    }
}

enum SMBMount {
    struct Failure: LocalizedError {
        let status: Int32
        var errorDescription: String? {
            status > 0 ? String(cString: strerror(status))
                : (SecCopyErrorMessageString(OSStatus(status), nil) as String?) ?? String(localized: "The server returned error \(status).")
        }
    }

    static func url(for server: SavedServer) -> URL? {
        var components = URLComponents()
        components.scheme = "smb"
        components.host = server.host
        if server.port != 445 { components.port = server.port }
        components.path = server.path.isEmpty ? "" : "/" + server.path
        return components.url
    }

    static func mount(_ server: SavedServer, password: String) async throws -> [URL] {
        guard let url = url(for: server) else { throw Failure(status: EINVAL) }
        let user = server.anonymous || server.user.isEmpty ? nil : server.user
        let pass = server.anonymous || password.isEmpty ? nil : password
        let guest = server.anonymous
        return try await Task.detached(priority: .userInitiated) {
            var mounts: Unmanaged<CFArray>?
            let open = NSMutableDictionary(object: "AllowUI", forKey: "UIOption" as NSString) // macOS pide lo que falte
            if guest { open["Guest"] = true }
            let status = NetFSMountURLSync(url as CFURL, nil, user as CFString?, pass as CFString?, open, nil, &mounts)
            if status == userCanceledErr { throw CancellationError() }
            guard status == 0 else { throw Failure(status: status) }
            return (mounts?.takeRetainedValue() as? [String] ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
        }.value
    }
}
