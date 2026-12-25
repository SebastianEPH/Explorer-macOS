import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork: abrir lo que por dentro es una carpeta pero se usa como un solo archivo (`.app`, `.workflow`,
/// `.prefPane`, `.photoslibrary`, `.rtfd`, `.xcodeproj`, `.utm`…).
///
/// El original entraba en cualquier carpeta, también en las apps: el doble clic en un juego enseñaba
/// «Contents». No hay lista de extensiones: macOS dice qué es un paquete (también los que registran
/// las apps instaladas). Si ninguna app lo abre (`.framework`, `.bundle`…), se entra como antes.
/// `files.openPackages` apagado = original.
@MainActor
enum PackageOpen {
    nonisolated static let key = "files.openPackages"
    nonisolated static let migratedKey = "files.openPackages.menuShown"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    enum Action: Equatable {
        case launch(URL)        // una app: se ejecuta
        case open(URL, URL)     // un documento: con su app
        case enter              // carpeta normal, o paquete que nadie abre
    }

    /// Sustituible en pruebas (nunca abrir apps de verdad): la app que se ejecuta, o el documento y su app.
    static var launcher: (Action) -> Void = { PackageOpen.run($0) }

    /// El destino real: `/Applications/Safari.app` es un enlace, y de un enlace macOS dice que no es paquete.
    nonisolated static func target(_ url: URL) -> URL { URL(fileURLWithPath: url.resolvingSymlinksInPath().path) }

    nonisolated static func isPackage(_ url: URL) -> Bool {
        (try? target(url).resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    static func action(for url: URL, savedApp: (String) -> URL? = { WindowsOpen.savedApp(forExtension: $0) },
                       defaultApp: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }) -> Action {
        let real = target(url)
        guard let values = try? real.resourceValues(forKeys: [.isPackageKey, .isApplicationKey, .contentTypeKey]),
              values.isPackage == true else { return .enter }
        if values.isApplication == true { return .launch(real) }
        // Complementos que macOS asigna a un programa interno: abrirlos no enseña nada.
        if let type = values.contentType,
           type.conforms(to: .applicationExtension) || type.identifier == "com.apple.quicklook-generator" { return .enter }
        guard let app = savedApp(real.pathExtension) ?? defaultApp(real) else { return .enter }
        return .open(real, app)
    }

    /// Enganche de `BrowserModel.open`. `true` = ya se ocupó; `false` = se entra, como el original.
    static func open(_ item: FileItem) -> Bool {
        guard isOn, item.isDirectory else { return false }
        let action = action(for: item.url)
        guard action != .enter else { return false }
        launcher(action)
        return true
    }

    /// Se comporta como una carpeta: se entra en ella (también al dejar algo arrastrado encima).
    static func isFolder(_ item: FileItem) -> Bool { item.isDirectory && !(isOn && isPackage(item.url)) }

    private static func run(_ action: Action) {
        let done: @Sendable (NSRunningApplication?, Error?) -> Void = { _, error in
            guard let error, (error as NSError).code != NSUserCancelledError else { return }
            let message = error.localizedDescription
            Task { @MainActor in
                let alert = NSAlert()
                alert.messageText = message
                alert.runCentered()
            }
        }
        switch action {
        case .launch(let app): NSWorkspace.shared.openApplication(at: app, configuration: .init(), completionHandler: done)
        case .open(let url, let app): NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init(), completionHandler: done)
        case .enter: break
        }
    }

    /// Una sola vez: con el doble clic ejecutando la app, «Mostrar contenido del paquete» es la forma de
    /// entrar, así que vuelve a salir aunque estuviera oculta. Después manda lo que se elija en Ajustes.
    nonisolated static func migrate(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)
        let hidden = defaults.string(forKey: ContextMenuSettings.hiddenKey) ?? ""
        guard !ContextMenuSettings.isVisible(.showPackageContents, scope: .folder, in: hidden) else { return }
        defaults.set(ContextMenuSettings.setting(.showPackageContents, scope: .folder, visible: true, in: hidden),
                     forKey: ContextMenuSettings.hiddenKey)
    }
}

/// Fork: `.command` y `.tool` sin permiso de ejecución (se pierde al descargarlos o al pasar por un zip de
/// Windows). Terminal solo dice que no tienes privilegios; aquí se pregunta, se da el permiso y se ejecuta.
/// No se toca la cuarentena de macOS. `files.runCommandFiles` apagado = original.
@MainActor
enum CommandFile {
    nonisolated static let key = "files.runCommandFiles"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Sustituibles en pruebas (nunca ejecutar nada de verdad).
    static var confirm: (URL) -> Bool = { CommandFile.ask($0) }
    static var launcher: (URL) -> Void = { NSWorkspace.shared.open($0) }

    nonisolated static func needsPermission(_ url: URL) -> Bool {
        ["command", "tool"].contains(url.pathExtension.lowercased())
            && FileManager.default.fileExists(atPath: url.path) && access(url.path, X_OK) != 0
    }

    /// Permiso de ejecución solo para el dueño; el resto de permisos queda igual.
    nonisolated static func allow(_ url: URL) throws {
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? 0o600
        try FileManager.default.setAttributes([.posixPermissions: mode | 0o100], ofItemAtPath: url.path)
    }

    /// Enganche de `BrowserModel.open`. `true` = ya se ocupó.
    static func open(_ item: FileItem) -> Bool {
        let url = PackageOpen.target(item.url)
        guard isOn, !item.isDirectory, needsPermission(url),
              WindowsOpen.savedApp(forExtension: url.pathExtension) == nil else { return false } // con otra app elegida no hace falta
        guard confirm(url) else { return true }
        do {
            try allow(url)
            launcher(url)
        } catch {
            let alert = NSAlert()
            alert.messageText = error.localizedDescription
            alert.runCentered()
        }
        return true
    }

    private static func ask(_ url: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Run “\(url.lastPathComponent)”?")
        alert.informativeText = String(localized: "It doesn’t have permission to run. Explorer will give it that permission and open it in Terminal. Do it only if you know where it comes from.")
        alert.addButton(withTitle: String(localized: "Run"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runCentered() == .alertFirstButtonReturn
    }
}

/// Ajustes → Archivos → Abrir y borrar.
struct PackageOpenToggle: View {
    @AppStorage(PackageOpen.key) private var on = false
    @AppStorage(CommandFile.key) private var commands = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Open apps instead of entering them", systemImage: "app.badge.checkmark")
            Text("Double-clicking a .app runs it. Everything else macOS treats as a single file (.workflow, .prefPane, .photoslibrary, .xcodeproj…) opens with its app. To see inside: right-click → Show Package Contents. Off: they open as folders, as before.")
        }
        SettingsPreviewBox(title: "Preview: double-click on “Game.app”") {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(for: .applicationBundle)).resizable().frame(width: 40, height: 40)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                if on {
                    Label("The app runs", systemImage: "play.fill")
                } else {
                    Label { Text(verbatim: "Contents") } icon: { Image(systemName: "folder.fill").foregroundStyle(.blue) }
                }
            }
        }
        Toggle(isOn: $commands) {
            Label("Run .command and .tool files without permission", systemImage: "terminal")
            Text("If a script lost its permission to run (common in downloads), asks and gives it before opening it in Terminal. Off: Terminal shows an error, as before.")
        }
        SettingsPreviewBox(title: "Preview: double-click on “install.command”") {
            Label(commands ? "Asks, then runs in Terminal" : "Terminal: you don’t have access privileges",
                  systemImage: commands ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(commands ? .green : .red)
        }
    }
}
