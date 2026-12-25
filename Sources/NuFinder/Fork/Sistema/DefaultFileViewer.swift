import AppKit
import Combine
import SwiftUI

/// Fork: Explorer como visor de archivos de macOS. Cuando otra app pide «Mostrar en Finder»
/// («Mostrar en carpeta» de Chrome, la lupa de las descargas de Safari, `open -R`…),
/// `NSWorkspace` mira el ajuste global `NSFileViewer` y, si apunta a Explorer, le manda
/// el archivo como un «abrir documento» corriente (comprobado con una app de prueba:
/// llega a `application(_:open:)` con la URL del archivo, no de su carpeta).
/// Explorer abre la carpeta que lo contiene y lo deja seleccionado.
///
/// Abrir carpetas (doble clic en el Dock, `open carpeta`) no se puede llevar a Explorer:
/// macOS rechaza cambiar la app de `public.folder` (`LSSetDefaultRoleHandlerForContentType`
/// y `NSWorkspace.setDefaultApplication` devuelven -50, comprobado en macOS 27).
@MainActor
enum DefaultFileViewer {
    nonisolated static let enabledKey = "fileViewer.enabled"
    nonisolated static let openInKey = "fileViewer.openIn"
    nonisolated static let systemKey = "NSFileViewer"
    nonisolated static let finderID = "com.apple.finder"

    enum OpenIn: String, CaseIterable, Identifiable {
        case tab, window
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .tab: "New tab in the front window"
            case .window: "New window"
            }
        }
        var symbol: String { self == .tab ? "plus.rectangle.on.rectangle" : "macwindow.badge.plus" }
    }

    /// Dónde vive el ajuste global de macOS. Solo la app instalada toca el de verdad:
    /// las pruebas y `swift run` usan uno en memoria.
    struct Store {
        var read: () -> String?
        var write: (String?) -> Void

        static var global: Store {
            Store(read: {
                CFPreferencesCopyValue(systemKey as CFString, kCFPreferencesAnyApplication,
                                       kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
            }, write: { value in
                CFPreferencesSetValue(systemKey as CFString, value as CFString?, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            })
        }

        static func memory(_ initial: String? = nil) -> Store {
            final class Box { var value: String? ; init(_ v: String?) { value = v } }
            let box = Box(initial)
            return Store(read: { box.value }, write: { box.value = $0 })
        }
    }

    static var store: Store = DefaultSettings.isInstalledApp ? .global : .memory()
    static var bundleID: String { Bundle.main.bundleIdentifier ?? "Explorer" }

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: enabledKey) }
    static func openIn(_ defaults: UserDefaults = .standard) -> OpenIn {
        OpenIn(rawValue: defaults.string(forKey: openInKey) ?? "") ?? .tab
    }
    /// macOS manda ahora «Mostrar en Finder» a Explorer.
    static var isSystemDefault: Bool { store.read() == bundleID }
    /// Otra app (Path Finder, ForkLift…) es el visor: apagar esto no la toca.
    static var otherViewer: String? {
        guard let value = store.read(), value != bundleID, value != finderID else { return nil }
        return value
    }

    /// Pone o quita Explorer como visor según el ajuste. Apagado no toca nada que no sea suyo.
    static func apply(_ defaults: UserDefaults = .standard) {
        if isOn(defaults) {
            if store.read() != bundleID { store.write(bundleID) }
        } else if store.read() == bundleID {
            store.write(nil) // vuelve el Finder
        }
        keepOwnRevealInFinder(isOn(defaults))
    }

    /// El «Mostrar en Finder» de Explorer debe seguir abriendo el Finder, no volver a Explorer:
    /// solo para esta app, en el dominio de argumentos (no se guarda en ningún sitio).
    static func keepOwnRevealInFinder(_ on: Bool) {
        var args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if on { args[systemKey] = finderID } else { args.removeValue(forKey: systemKey) }
        UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
    }

    nonisolated(unsafe) private static var observer: NSObjectProtocol?
    nonisolated(unsafe) private static var lastApplied: Bool?

    /// Al arrancar (una línea en `AppDelegate`) y cada vez que cambia el ajuste.
    static func start() {
        takeOverOpenEvents()
        applyIfChanged()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { applyIfChanged() }
        }
    }

    private static func applyIfChanged() {
        let on = isOn()
        // Al arrancar siempre (alguien pudo cambiar el ajuste global desde fuera).
        guard lastApplied != on else { return }
        lastApplied = on
        apply()
    }

    // MARK: lo que llega de otras apps

    /// SwiftUI se queda con el «abrir documento» (lo manda a `onOpenURL` y abre otra ventana
    /// del `WindowGroup` con las mismas pestañas) y `application(_:open:)` nunca llega
    /// (visto en la app instalada con `open -R`). Explorer lo recibe directamente de macOS.
    /// Se instala al empezar y al terminar de arrancar: AppKit pone el suyo en medio.
    static func takeOverOpenEvents() {
        NSAppleEventManager.shared().setEventHandler(
            OpenEventHandler.shared, andSelector: #selector(OpenEventHandler.handle(_:reply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    /// Las URL de un «abrir documento» (una o una lista).
    nonisolated static func urls(in event: NSAppleEventDescriptor) -> [URL] {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return [] }
        func url(_ item: NSAppleEventDescriptor?) -> URL? {
            guard let data = item?.coerce(toDescriptorType: DescType(typeFileURL))?.data else { return nil }
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if direct.numberOfItems == 0 { return url(direct).map { [$0] } ?? [] }
        return (1...direct.numberOfItems).compactMap { url(direct.atIndex($0)) }
    }

    struct Target: Equatable {
        let folder: URL
        let select: [URL]
    }

    /// Qué abrir: una carpeta se abre tal cual; un archivo (o un paquete, como una app)
    /// se muestra seleccionado en la carpeta que lo contiene. Varios de la misma carpeta, juntos.
    nonisolated static func targets(for urls: [URL],
                                    isFolder: (URL) -> Bool = { url in
                                        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]))
                                            .map { $0.isDirectory == true && $0.isPackage != true } ?? false
                                    }) -> [Target] {
        var result: [Target] = []
        for url in urls where url.isFileURL {
            let url = url.standardizedFileURL
            if isFolder(url) {
                result.append(Target(folder: url, select: []))
                continue
            }
            let parent = url.deletingLastPathComponent()
            if let index = result.firstIndex(where: { $0.folder == parent && !$0.select.isEmpty }) {
                result[index] = Target(folder: parent, select: result[index].select + [url])
            } else {
                result.append(Target(folder: parent, select: [url]))
            }
        }
        return result
    }

    /// Para pruebas: abrir ventana (por defecto, la de verdad).
    nonisolated(unsafe) static var openWindow: @MainActor (URL) -> Void = { WindowService.open(at: $0) }

    /// `application(_:open:)`: lo que otra app pidió mostrar o abrir.
    static func open(_ urls: [URL], defaults: UserDefaults = .standard) {
        let files = urls.filter(\.isFileURL)
        for url in urls where !url.isFileURL { front()?.handleDeepLink(url) } // freeloader:// como antes
        guard !files.isEmpty else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        for target in targets(for: files) { show(target, in: openIn(defaults)) }
    }

    /// Para pruebas: la ventana a la que van las pestañas (otras suites tienen ventanas delante).
    nonisolated(unsafe) static var front: @MainActor () -> BrowserModel? = { frontBrowser() }

    /// La ventana de Explorer que está delante (la activa, o la primera visible).
    static func frontBrowser() -> BrowserModel? {
        for window in NSApp.orderedWindows where window.isVisible {
            if let browser = KeyWindowFocus.shared.browser(for: window) { return browser }
        }
        return nil
    }

    private static func show(_ target: Target, in mode: OpenIn, attempt: Int = 0) {
        if mode == .tab, let browser = front() {
            if let window = NSApp.orderedWindows.first(where: { KeyWindowFocus.shared.browser(for: $0) === browser }) {
                window.makeKeyAndOrderFront(nil)
            }
            let here = browser.currentURL.resolvingSymlinksInPath().standardizedFileURL
            if here != target.folder.resolvingSymlinksInPath().standardizedFileURL {
                browser.newTab(at: target.folder)
            } else { browser.leaveSearch() } // con una búsqueda abierta el archivo no se vería
            select(target, in: browser)
            return
        }
        // Al abrir Explorer desde otra app, la ventana principal tarda un momento en aparecer.
        if mode == .tab, attempt < 6, NSApp.windows.allSatisfy({ !$0.isVisible }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                MainActor.assumeIsolated { show(target, in: mode, attempt: attempt + 1) }
            }
            return
        }
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        openWindow(target.folder)
        guard !target.select.isEmpty else { return }
        Task { @MainActor in
            for _ in 0..<40 {
                if let window = NSApp.windows.first(where: { !before.contains(ObjectIdentifier($0)) }),
                   let browser = KeyWindowFocus.shared.browser(for: window) {
                    select(target, in: browser)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Selecciona lo pedido en cuanto la carpeta termina de leerse y lo pone a la vista.
    static func select(_ target: Target, in browser: BrowserModel) {
        guard !target.select.isEmpty else { return }
        let names = Set(target.select.map(\.lastPathComponent))
        let folder = target.folder.resolvingSymlinksInPath().standardizedFileURL.path
        Task { @MainActor in
            for _ in 0..<100 { // hasta 5 s: una carpeta enorme tarda en leerse
                let showing = browser.currentURL.resolvingSymlinksInPath().standardizedFileURL.path == folder
                guard showing else { return } // el usuario ya se fue a otra carpeta
                let found = browser.items.filter { names.contains($0.url.lastPathComponent) }
                if !found.isEmpty, !browser.isLoading {
                    browser.selection = Set(found.map(\.url))
                    RevealScroll.requests.send(RevealScroll.Request(browser: browser, url: found[0].url))
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

final class OpenEventHandler: NSObject, Sendable {
    static let shared = OpenEventHandler()
    @objc func handle(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let urls = DefaultFileViewer.urls(in: event)
        MainActor.assumeIsolated { DefaultFileViewer.open(urls) }
    }
}

/// Desplaza la lista o la cuadrícula hasta el archivo mostrado desde otra app.
/// Sin `@Published` (no se repite a ventanas nuevas) y con el modelo en `weak`.
@MainActor
enum RevealScroll {
    struct Request {
        weak var browser: BrowserModel?
        let url: URL
        var anchor: UnitPoint? = .center // nil = lo justo para que se vea
    }
    static let requests = PassthroughSubject<Request, Never>()
}

private struct RevealScrollModifier: ViewModifier {
    let browser: BrowserModel

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onReceive(RevealScroll.requests) { request in
                guard request.browser === browser else { return }
                // Un instante después: la cuadrícula/lista tiene que haber recibido los archivos.
                DispatchQueue.main.async { proxy.scrollTo(request.url, anchor: request.anchor) }
            }
        }
    }
}

extension View {
    /// Fork: una línea en la lista y en la cuadrícula de `FileListView`.
    func revealScroll(_ browser: BrowserModel) -> some View {
        modifier(RevealScrollModifier(browser: browser))
    }
}

// MARK: Ajustes

struct DefaultFileViewerSection: View {
    @AppStorage(DefaultFileViewer.enabledKey) private var enabled = false
    @AppStorage(DefaultFileViewer.openInKey) private var openIn = DefaultFileViewer.OpenIn.tab.rawValue
    @State private var isDefault = DefaultFileViewer.isSystemDefault
    @State private var other = DefaultFileViewer.otherViewer

    var body: some View {
        Section {
            DefaultFileViewerPreview(explorer: enabled)
            Toggle(isOn: $enabled) {
                Label("Show files in Explorer instead of Finder", systemImage: "folder.badge.gearshape")
                Text("When another app asks to show a file (“Show in Folder” in Chrome, the magnifier in Safari’s downloads, “Show in Finder” in other apps), Explorer opens its folder with the file selected. Off: Finder, as before.")
            }
            HStack(spacing: 6) {
                Image(systemName: isDefault ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDefault ? Color.green : Color.secondary)
                Text(isDefault ? "macOS sends “Show in Finder” to Explorer." : "macOS sends “Show in Finder” to Finder.")
                    .font(.callout)
            }
            if !enabled, let other {
                Text("Another app is set as the file viewer (\(other)). Turning this on replaces it; turning it off again restores Finder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker(selection: $openIn) {
                ForEach(DefaultFileViewer.OpenIn.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode.rawValue)
                }
            } label: {
                Label("Where to show it", systemImage: "rectangle.stack")
                Text("If the front window already shows that folder, the file is just selected there.")
            }
            .disabled(!enabled)
            if !enabled {
                DisabledReason("Only when Explorer shows the files. Turn on “Show files in Explorer instead of Finder” above.")
            }
            Text("Opening folders from the Dock or from other apps keeps going to Finder: macOS doesn’t let another app take that over.")
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("Default File Viewer")
        }
        .onChange(of: enabled) { _, _ in
            DefaultFileViewer.apply()
            isDefault = DefaultFileViewer.isSystemDefault
            other = DefaultFileViewer.otherViewer
        }
        .onAppear {
            isDefault = DefaultFileViewer.isSystemDefault
            other = DefaultFileViewer.otherViewer
        }
    }
}

/// Vista previa: una descarga de un navegador con «Mostrar en carpeta» y la app que se abre.
private struct DefaultFileViewerPreview: View {
    let explorer: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "photo").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "foto.jpg").font(.caption.weight(.medium))
                    Text("Show in Folder").font(.caption2).foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Image(nsImage: icon).resizable().frame(width: 36, height: 36)
                Text(verbatim: explorer ? "Explorer" : "Finder").font(.caption)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    private var icon: NSImage {
        if explorer { return NSApp.applicationIconImage ?? NSImage() }
        return NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
    }
}
