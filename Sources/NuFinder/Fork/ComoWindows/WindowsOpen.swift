import AppKit
import SwiftUI

/// Fork: «¿Cómo quieres abrir este archivo?» de Windows. Si ninguna app abre una extensión
/// (macOS mostraría un error), se elige una de la lista; con «Usar siempre esta aplicación…»
/// queda como app por defecto de esa extensión (en macOS, como «Abrir siempre con»; si macOS no lo
/// permite, solo en Explorer). `windows.openPrompt` apagado = original.
@MainActor
enum WindowsOpen {
    static let key = "windows.openPrompt"
    static let mapKey = "windows.openWith" // extensión → ruta de la app (solo Explorer)

    /// Sustituible en pruebas: abre `url` con la app.
    static var launcher: (URL, URL) -> Void = { url, app in
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    /// Sustituible en pruebas: (app elegida, usar siempre) o nil.
    static var chooser: (URL, Bool) -> (URL, Bool)? = { url, hasApp in WindowsOpen.prompt(url, hasDefault: hasApp) }
    /// Sustituible en pruebas: hacerla app por defecto en macOS (nunca en pruebas).
    static var systemDefault: (URL, URL) -> Void = { app, url in Task { try? await FileActionService.setDefaultApplication(app, for: url) } }

    static func savedApp(forExtension ext: String, _ defaults: UserDefaults = .standard) -> URL? {
        guard let path = (defaults.dictionary(forKey: mapKey) as? [String: String])?[ext.lowercased()],
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func remember(_ app: URL, forExtension ext: String, _ defaults: UserDefaults = .standard) {
        var map = defaults.dictionary(forKey: mapKey) as? [String: String] ?? [:]
        map[ext.lowercased()] = app.path
        defaults.set(map, forKey: mapKey)
    }

    /// Enganche de `BrowserModel.open`. `true` = ya se ocupó.
    static func open(_ item: FileItem) -> Bool {
        guard UserDefaults.standard.bool(forKey: key), !item.isDirectory else { return false }
        let ext = item.url.pathExtension
        guard !ext.isEmpty else { return false }
        if let app = savedApp(forExtension: ext) { launcher(item.url, app); return true }
        guard NSWorkspace.shared.urlForApplication(toOpen: item.url) == nil else { return false }
        choose(for: item.url, hasDefault: false)
        return true
    }

    /// «Abrir con → Elegir otra aplicación…».
    static func choose(for url: URL, hasDefault: Bool = true) {
        guard let (app, always) = chooser(url, hasDefault) else { return }
        launcher(url, app)
        guard always, !url.pathExtension.isEmpty else { return }
        remember(app, forExtension: url.pathExtension)
        systemDefault(app, url)
    }

    static func prompt(_ url: URL, hasDefault: Bool) -> (URL, Bool)? {
        let alert = NSAlert()
        alert.messageText = String(localized: "How do you want to open “\(url.lastPathComponent)”?")
        alert.informativeText = hasDefault
            ? String(localized: "Choose an app.")
            : String(localized: "No app on this Mac opens “.\(url.pathExtension)” files. Choose one.")
        let suggested = NSWorkspace.shared.urlsForApplications(toOpen: url)
        var apps = suggested + OpenWithPrompt.applications().filter { !suggested.contains($0) }
        apps.insert(OpenWithPrompt.textEdit, at: min(suggested.count, apps.count))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 30, width: 300, height: 26))
        for app in apps {
            let item = NSMenuItem(title: FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""), action: nil, keyEquivalent: "")
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            popup.menu?.addItem(item)
        }
        let always = NSButton(checkboxWithTitle: String(localized: "Always use this app to open .\(url.pathExtension) files"), target: nil, action: nil)
        always.frame = NSRect(x: 0, y: 0, width: 300, height: 22)
        always.isHidden = url.pathExtension.isEmpty
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 58))
        box.addSubview(popup)
        box.addSubview(always)
        alert.accessoryView = box
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runCentered() == .alertFirstButtonReturn, apps.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return (apps[popup.indexOfSelectedItem], always.state == .on)
    }
}
