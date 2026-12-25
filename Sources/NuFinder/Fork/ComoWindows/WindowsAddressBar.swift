import AppKit
import SwiftUI

/// Lo que entiende la barra de direcciones de Windows además de rutas: `cmd`/`powershell`/`wt`
/// abren la terminal aquí, `%USERPROFILE%` y compañía, `shell:downloads`…, rutas relativas a la
/// carpeta actual, `\` como separador, direcciones web y nombres de apps (`calc`, `notepad`).
@MainActor
enum WindowsAddressBar {
    enum Target: Equatable {
        case folder(URL), file(URL), terminal, web(URL), app(URL)
    }

    nonisolated static let terminalWords: Set<String> = ["cmd", "cmd.exe", "powershell", "pwsh", "wt", "terminal"]
    nonisolated static let appAliases: [String: String] = [
        "calc": "Calculator", "notepad": "TextEdit", "mspaint": "Preview", "control": "System Settings",
        "taskmgr": "Activity Monitor", "explorer": "Explorer",
    ]

    /// Pura (con `exists` sustituible) para probarla.
    nonisolated static func resolve(_ raw: String, current: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                    exists: (String) -> (exists: Bool, isDirectory: Bool) = WindowsAddressBar.fileExists,
                                    appFolders: [URL] = WindowsAddressBar.appFolders) -> Target? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if terminalWords.contains(lower) { return .terminal }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: text) { return .web(url) }
        if lower.hasPrefix("www."), let url = URL(string: "https://\(text)") { return .web(url) }

        var path = expandVariables(text, home: home).replacingOccurrences(of: "\\", with: "/")
        if let shell = shellFolder(lower, home: home) { path = shell.path }
        path = NSString(string: path).expandingTildeInPath
        let absolute = path.hasPrefix("/") ? URL(fileURLWithPath: path) : current.appendingPathComponent(path)
        let found = exists(absolute.standardizedFileURL.path)
        if found.exists { return found.isDirectory ? .folder(absolute.standardizedFileURL) : .file(absolute.standardizedFileURL) }

        let appName = appAliases[lower] ?? text
        for folder in appFolders {
            let app = folder.appendingPathComponent(appName.hasSuffix(".app") ? appName : "\(appName).app")
            if exists(app.path).exists { return .app(app) }
        }
        return nil
    }

    nonisolated static func fileExists(_ path: String) -> (exists: Bool, isDirectory: Bool) {
        var dir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &dir)
        return (exists, dir.boolValue)
    }

    nonisolated static let appFolders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                                         NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0) }

    nonisolated static func expandVariables(_ text: String, home: URL) -> String {
        let library = home.appendingPathComponent("Library")
        let values: [String: String] = [
            "USERPROFILE": home.path, "HOMEPATH": home.path, "HOME": home.path,
            "APPDATA": library.appendingPathComponent("Application Support").path,
            "LOCALAPPDATA": library.appendingPathComponent("Application Support").path,
            "TEMP": NSTemporaryDirectory(), "TMP": NSTemporaryDirectory(),
            "PROGRAMFILES": "/Applications", "SYSTEMROOT": "/System", "WINDIR": "/System",
            "SYSTEMDRIVE": "/", "PUBLIC": "/Users/Shared",
        ]
        var result = text
        for (name, value) in values {
            result = result.replacingOccurrences(of: "%\(name)%", with: value, options: .caseInsensitive)
            result = result.replacingOccurrences(of: "$\(name)", with: value)
        }
        return result
    }

    nonisolated static func shellFolder(_ lower: String, home: URL) -> URL? {
        guard lower.hasPrefix("shell:") else { return nil }
        let map: [String: String] = [
            "shell:downloads": "Downloads", "shell:desktop": "Desktop", "shell:documents": "Documents",
            "shell:personal": "Documents", "shell:my pictures": "Pictures", "shell:pictures": "Pictures",
            "shell:my music": "Music", "shell:music": "Music", "shell:my video": "Movies", "shell:videos": "Movies",
            "shell:profile": "", "shell:recyclebinfolder": ".Trash", "shell:appdata": "Library/Application Support",
        ]
        if lower == "shell:programfiles" || lower == "shell:appsfolder" { return URL(fileURLWithPath: "/Applications") }
        guard let relative = map[lower] else { return nil }
        return relative.isEmpty ? home : home.appendingPathComponent(relative)
    }

    /// Enganche en `navigateFromAddress`. `true` = ya está hecho.
    static func handle(_ text: String, in browser: BrowserModel) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.addressBarKey) else { return false }
        let current = HomePage.realFolder(browser.currentURL)
        switch resolve(text, current: current) {
        case .folder(let url)?: browser.navigate(to: url)
        case .file(let url)?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            if let item = FileItem.load(url) { browser.open(item) } else { NSWorkspace.shared.open(url) }
        case .terminal?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            TerminalService.open(at: current)
        case .web(let url)?, .app(let url)?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            NSWorkspace.shared.open(url)
        case nil: return false
        }
        browser.requestAddressBlur()
        return true
    }
}
