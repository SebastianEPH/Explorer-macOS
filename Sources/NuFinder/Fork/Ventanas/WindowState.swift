import ServiceManagement
import AppKit
import SwiftUI

/// Fork: estado de cada ventana. Antes el panel dividido era un ajuste global
/// (`showsSplitPane`) y al abrirlo en una ventana se abría en todas.
@MainActor
final class WindowSplitPanes: ObservableObject {
    static let shared = WindowSplitPanes()
    static let lastUsedKey = "showsSplitPane" // la ventana nueva empieza como la última que se usó

    /// Ajustes → General → Barra de herramientas. Apagado = la ventana nueva copia a la última.
    static let cleanKey = "windows.newWindowsClean"

    var startValue: Bool { !defaults.bool(forKey: Self.cleanKey) && defaults.bool(forKey: Self.lastUsedKey) }

    /// Por ventana y sin retenerla. Con `ObjectIdentifier` como clave, una ventana nueva podía reutilizar el
    /// de otra ya cerrada y abrirse con su panel dividido.
    private let states = NSMapTable<BrowserModel, NSNumber>.weakToStrongObjects()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Valor con el que empezó cada ventana (sin avisar, para poder fijarlo al dibujar).
    private let initial = NSMapTable<BrowserModel, NSNumber>.weakToStrongObjects()

    func isOn(_ window: BrowserModel) -> Bool {
        if let value = states.object(forKey: window) ?? initial.object(forKey: window) { return value.boolValue }
        let value = startValue // se fija una vez: luego no cambia con las otras ventanas
        initial.setObject(NSNumber(value: value), forKey: window)
        return value
    }

    func set(_ value: Bool, for window: BrowserModel) {
        objectWillChange.send()
        states.setObject(NSNumber(value: value), forKey: window)
        defaults.set(value, forKey: Self.lastUsedKey)
    }

    func toggle(_ window: BrowserModel) { set(!isOn(window), for: window) }

    func binding(_ window: BrowserModel) -> Binding<Bool> {
        Binding(get: { self.isOn(window) }, set: { self.set($0, for: window) })
    }

    /// Panel dividido de la ventana activa (para los menús y la paleta de comandos).
    var keyWindowBinding: Binding<Bool> {
        Binding(
            get: { KeyWindowFocus.shared.windowBrowser.map(self.isOn) ?? false },
            set: { value in KeyWindowFocus.shared.windowBrowser.map { self.set(value, for: $0) } }
        )
    }
}

/// Panel de vista previa. Con «ventanas nuevas limpias» cada ventana tiene el suyo (el de Ajustes es
/// con el que empiezan); apagado = uno para todas, como el original.
@MainActor
final class WindowPreview: ObservableObject {
    static let shared = WindowPreview()
    static let key = "previewPane.visible"

    private let states = NSMapTable<BrowserModel, NSNumber>.weakToStrongObjects()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var usual: Bool { defaults.object(forKey: Self.key) == nil || defaults.bool(forKey: Self.key) }
    private var perWindow: Bool { defaults.bool(forKey: WindowSplitPanes.cleanKey) }

    func isOn(_ window: BrowserModel) -> Bool {
        perWindow ? states.object(forKey: window)?.boolValue ?? usual : usual
    }

    func set(_ value: Bool, for window: BrowserModel) {
        objectWillChange.send()
        if perWindow { states.setObject(NSNumber(value: value), forKey: window) }
        else { defaults.set(value, forKey: Self.key) }
    }

    func binding(_ window: BrowserModel) -> Binding<Bool> {
        Binding(get: { self.isOn(window) }, set: { self.set($0, for: window) })
    }

    /// El de la ventana activa (menús y la X del panel).
    var keyWindowBinding: Binding<Bool> {
        Binding(
            get: { KeyWindowFocus.shared.windowBrowser.map(self.isOn) ?? self.usual },
            set: { value in KeyWindowFocus.shared.windowBrowser.map { self.set(value, for: $0) } }
        )
    }
}

struct CleanWindowsToggle: View {
    @AppStorage(WindowSplitPanes.cleanKey) private var clean = false

    var body: some View {
        Toggle(isOn: $clean) {
            Label("New windows start clean", systemImage: "macwindow.badge.plus")
            Text("Each window has its own two panels, preview and hidden files: what you turn on in one doesn’t appear in the others.")
        }
        SettingsPreviewBox(title: "Preview: the new window, when the other one has two panels") {
            HStack(spacing: 1) {
                ForEach(0..<(clean ? 1 : 2), id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(0..<3, id: \.self) { _ in Label { Text(verbatim: "—") } icon: { Image(systemName: "folder.fill") } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            .font(.caption)
        }
    }
}

/// Fork: pone la carpeta en la ventana a la que pertenece la vista. Antes se usaba
/// `NSApp.keyWindow`, que al abrir una ventana nueva aún era la anterior y le cambiaba
/// la ruta (y «Reabrir ventana cerrada» abría otra carpeta).
struct WindowRepresentedURL: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let url = url
        DispatchQueue.main.async {
            guard let window = view.window, window.representedURL != url else { return }
            window.representedURL = url
        }
    }
}

/// Fork: la ventana del Dock. Sin ventanas visibles, SwiftUI creaba otra del grupo
/// principal que compartía el mismo modelo con la anterior; ahora se recupera una
/// minimizada o se abre una ventana nueva e independiente en la carpeta de inicio.
@MainActor
enum DockReopen {
    static func reopen(_ app: NSApplication) -> Bool {
        let browserWindows = app.windows.filter { KeyWindowFocus.shared.isBrowserWindow($0) }
        if let minimized = browserWindows.first(where: \.isMiniaturized) {
            minimized.deminiaturize(nil)
        } else if let hidden = browserWindows.first {
            hidden.makeKeyAndOrderFront(nil)
        } else {
            WindowService.open(at: BehaviorSettings.startURL() ?? FileManager.default.homeDirectoryForCurrentUser)
        }
        app.activate(ignoringOtherApps: true)
        return false
    }
}

/// Fork: quita los datos de «Espacios de trabajo», que se eliminó de la app.
enum RemovedFeatures {
    static func cleanDefaults(_ defaults: UserDefaults = .standard) {
        for key in ["savedWorkspaces", "launchWorkspaceID", "toolbar.showsWorkspaces", "finderRedirect.enabled", "open.foldersInNewTab", "tabs.memoryLimit", "toolbar.viewButtons", "toolbar.viewButtons.showsCompact", "list.dimSelected", "list.dimAmount"] {
            defaults.removeObject(forKey: key)
        }
    }

    /// «Finder abre Explorer» se quitó: era lo único que la registraba al inicio de sesión.
    static func unregisterLoginItem() {
        guard Bundle.main.bundleIdentifier == "com.miguelrodriguez.NuFinder",
              SMAppService.mainApp.status == .enabled else { return }
        try? SMAppService.mainApp.unregister()
    }
}

/// Fork: las ventanas de `WindowService` se liberaban solas al cerrarse
/// (`isReleasedWhenClosed`), y si algo aún las tenía, la app se caía.
@MainActor
enum WindowLifetime {
    private(set) static var windows: Set<NSWindow> = []

    static func keep(_ window: NSWindow) {
        window.isReleasedWhenClosed = false
        windows.insert(window)
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak window] _ in
            MainActor.assumeIsolated {
                if let window { windows.remove(window) }
            }
        }
    }
}
