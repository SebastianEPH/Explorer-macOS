import AppKit
import SwiftUI

/// Fork: pestaña cuya carpeta ya no existe (borrada, movida o en un disco que se quitó).
/// Antes se quedaban en pantalla los archivos de la otra pestaña, o salía un aviso suelto.
/// `tabs.missingFolder`: "" = original (aviso del sistema), "message" = lo explica la propia pestaña,
/// "close" = la pestaña se cierra sola (las fijadas y la última no: enseñan el mensaje).
enum MissingFolders {
    static let key = "tabs.missingFolder"
    enum Style: String { case original = "", message, close }

    static func style(_ defaults: UserDefaults = .standard) -> Style {
        Style(rawValue: defaults.string(forKey: key) ?? "") ?? .original
    }

    /// ¿El fallo al leer es que la carpeta no existe? (sin permiso u otros fallos: aviso de siempre)
    static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOENT) { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error).map(isMissing) ?? false
    }

    /// Nombre del disco si la carpeta estaba en uno que ya no está conectado.
    static func missingDisk(_ url: URL, isMounted: (URL) -> Bool = MountedDisks.isMounted) -> String? {
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return nil }
        return isMounted(URL(fileURLWithPath: "/Volumes/\(parts[2])")) ? nil : parts[2]
    }

    /// La carpeta superior más cercana que sí existe.
    static func nearestExisting(_ url: URL) -> URL {
        var path = (url.standardizedFileURL.path as NSString).deletingLastPathComponent
        var isDirectory: ObjCBool = false
        while path != "/", !path.isEmpty {
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return URL(fileURLWithPath: path.isEmpty ? "/" : path, isDirectory: true)
    }

    @MainActor static func shows(_ browser: BrowserModel) -> Bool {
        style() != .original && browser.missingFolders.contains(browser.currentURL.path) && browser.searchText.isEmpty
    }

    /// Lectura fallida de la carpeta abierta. `false` = no es cosa nuestra (aviso original).
    @MainActor static func handle(_ error: Error, in browser: BrowserModel, defaults: UserDefaults = .standard) -> Bool {
        let style = style(defaults)
        guard style != .original, isMissing(error) else { return false }
        browser.missingFolders.insert(browser.currentURL.path)
        browser.selection.removeAll()
        if style == .close { browser.closeTab(browser.activeTabID) } // fijada o última: no se cierra
        return true
    }

    /// Mira todas las pestañas (fuera del hilo principal): las que ya no existen se marcan y, si la
    /// carpeta abierta vuelve a existir (disco conectado otra vez), se abre sola.
    @MainActor static func refresh(_ browser: BrowserModel, defaults: UserDefaults = .standard) async {
        let style = style(defaults)
        guard style != .original else { return }
        let paths = browser.tabs.map(\.url).filter { !HomePage.isHome($0) }.map(\.path)
        let missing = await BackgroundWork.run { Set(paths.filter { !FileManager.default.fileExists(atPath: $0) }) }
        let current = browser.currentURL.path
        guard paths.contains(current) || HomePage.isHome(browser.currentURL) else { return } // cambió mientras tanto
        let was = browser.missingFolders.contains(current)
        if browser.missingFolders != missing { browser.missingFolders = missing }
        if was != missing.contains(current) { browser.selectTab(browser.activeTabID) } // vuelve a leer y a vigilar la carpeta
        if style == .close {
            for tab in browser.tabs where missing.contains(tab.url.path) { browser.closeTab(tab.id) }
        }
    }
}

/// Mensaje dentro de la pestaña.
struct MissingFolderView: View {
    @EnvironmentObject private var browser: BrowserModel

    var body: some View {
        let url = browser.currentURL
        let nearest = MissingFolders.nearestExisting(url)
        let disk = MissingFolders.missingDisk(url)
        let canClose = browser.tabs.count > 1 && browser.tabs.first { $0.id == browser.activeTabID }?.isPinned != true
        MissingFolderMessage(name: url.lastPathComponent, path: url.path, disk: disk) {
            if canClose {
                Button("Close Tab") { browser.closeTab(browser.activeTabID) }.buttonStyle(.borderedProminent)
            }
            if disk != nil {
                Button("Go to “This Mac”") { browser.navigate(to: HomePage.url) }
            } else {
                Button("Go to “\(FolderDisplayName.name(for: nearest))”") { browser.navigate(to: nearest) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MissingFolderMessage<Actions: View>: View {
    let name: String
    let path: String
    let disk: String?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: disk == nil ? "questionmark.folder" : "externaldrive.badge.xmark")
                .font(.system(size: 44)).foregroundStyle(.secondary)
            Group {
                if let disk { Text("The disk “\(disk)” is not connected") } else { Text("“\(name)” no longer exists") }
            }
            .font(.title3.bold()).multilineTextAlignment(.center)
            Group {
                if disk == nil { Text("The folder was deleted, moved or renamed.") }
                else { Text("Connect it again and this folder will open by itself.") }
            }
            .foregroundStyle(.secondary)
            Text(verbatim: path).font(.caption).foregroundStyle(.tertiary)
                .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack(spacing: 10) { actions() }.padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: 560)
    }
}

/// Comprueba las pestañas al abrir la ventana, al volver a Explorer, al quitar o conectar un disco y,
/// mientras haya alguna sin carpeta, cada 2 s.
private struct MissingFolderWatch: ViewModifier {
    @ObservedObject var browser: BrowserModel

    func body(content: Content) -> some View {
        let disks = NSWorkspace.shared.notificationCenter
        content
            .task(id: browser.missingFolders.isEmpty) {
                await MissingFolders.refresh(browser)
                while !Task.isCancelled, !browser.missingFolders.isEmpty {
                    try? await Task.sleep(for: .seconds(2))
                    if Task.isCancelled { return }
                    await MissingFolders.refresh(browser)
                }
            }
            .onReceive(disks.publisher(for: NSWorkspace.didUnmountNotification)) { _ in check() }
            .onReceive(disks.publisher(for: NSWorkspace.didMountNotification)) { _ in check() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in check() }
    }

    private func check() { Task { await MissingFolders.refresh(browser) } }
}

extension View {
    func missingFolderWatch(_ browser: BrowserModel) -> some View { modifier(MissingFolderWatch(browser: browser)) }
}

/// Ajustes → Inicio → Pestañas.
struct MissingFolderSection: View {
    @AppStorage(MissingFolders.key) private var style = ""

    var body: some View {
        Section("Tabs Whose Folder No Longer Exists") {
            Picker(selection: $style) {
                Text("Explain it in the tab").tag("message")
                Text("Close the tab").tag("close")
                Text("Only an alert (original)").tag("")
            } label: {
                Label("If the folder is gone", systemImage: "questionmark.folder")
                Text("When a tab’s folder is deleted, moved, or its disk is removed. Pinned tabs and the last tab are never closed: they show the message.")
            }
            SettingsPreviewBox(title: "Preview") {
                Group {
                    switch MissingFolders.Style(rawValue: style) ?? .original {
                    case .message:
                        MissingFolderMessage(name: "Proyecto", path: "/Users/yo/Proyecto", disk: nil) {
                            Button("Close Tab") {}.buttonStyle(.borderedProminent)
                        }
                        .allowsHitTesting(false)
                    case .close:
                        HStack(spacing: 10) {
                            Label("Proyecto", systemImage: "questionmark.folder").strikethrough().foregroundStyle(.tertiary)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Label("Descargas", systemImage: "folder")
                        }
                    case .original:
                        Label("Alert: the folder could not be opened", systemImage: "exclamationmark.triangle")
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
