import AppKit
import SwiftUI

/// Fork: página «Este Mac», como «Este equipo» de Windows: favoritos y discos en grande.
/// No es una carpeta del disco: es una ruta reservada (`/.explorer-home`) que nunca existe, así las
/// pestañas, el historial y la sesión guardada la tratan como una más. Se abre en pestañas y ventanas
/// nuevas si se elige en Ajustes → Inicio (valor `@home`); sin elegirla, todo es como el original.
enum HomePage {
    static let url = URL(filePath: "/.explorer-home", directoryHint: .isDirectory)
    /// Valor guardado en los ajustes de carpeta (inicio, pestaña nueva, ventana nueva).
    static let value = "@home"
    static let symbol = "desktopcomputer"

    static let newWindowKey = "windows.newFolder"     // "" = carpeta actual (original)
    static let sidebarKey = "sidebar.showsHome"
    static let showsFavoritesKey = "home.showsFavorites"
    static let showsDisksKey = "home.showsDisks"
    static let tileWidthKey = "home.tileWidth"
    static let defaultTileWidth = 220.0
    static let migratedKey = "home.migrated"

    static var title: String { String(localized: "This Mac") }

    static func isHome(_ url: URL) -> Bool { url.isFileURL && url.path == "/.explorer-home" || AirDropPage.isPage(url) || NetworkPage.isPage(url) }
    /// Título e icono de la página (Este Mac o AirDrop).
    static func title(for url: URL) -> String { AirDropPage.isPage(url) ? "AirDrop" : NetworkPage.isPage(url) ? String(localized: "Network") : title }
    static func symbol(for url: URL) -> String { AirDropPage.isPage(url) ? AirDropPage.symbol : NetworkPage.isPage(url) ? NetworkPage.symbol : symbol }

    /// nil si es la página (para lo que necesita una carpeta de verdad).
    static func folderOnly(_ url: URL) -> URL? { isHome(url) ? nil : url }

    /// Para buscar o abrir la terminal desde la página: la carpeta personal.
    static func realFolder(_ url: URL) -> URL {
        folderOnly(url) ?? FileManager.default.homeDirectoryForCurrentUser
    }

    /// Ruta para el historial y la barra de dirección.
    static func label(_ url: URL) -> String { isHome(url) ? title(for: url) : url.path }

    /// Dónde se abre una ventana nueva pedida desde `current`.
    static func newWindowURL(from current: URL, _ defaults: UserDefaults = .standard) -> URL {
        BehaviorSettings.folderURL(defaults.string(forKey: newWindowKey) ?? "") ?? current
    }

    /// Una sola vez: quien tenía guardado «carpeta actual» (vacío) pasa a la página nueva.
    /// Lo guardado gana a los valores por defecto, así que con `DefaultSettings.mine` no bastaba.
    static func migrate(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        for key in [BehaviorSettings.newTabFolderKey, BehaviorSettings.startFolderKey, newWindowKey]
        where (defaults.string(forKey: key) ?? "").isEmpty {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: migratedKey)
    }

    /// true = en la página no se puede crear ni pegar; deja el aviso en la ventana.
    @MainActor
    static func blocks(_ destination: URL, in browser: BrowserModel) -> Bool {
        guard isHome(destination) else { return false }
        browser.errorMessage = String(localized: "“This Mac” is not a folder. Open a disk or a folder first.")
        return true
    }
}

// MARK: - Discos

struct HomeVolume: Identifiable, Equatable, Sendable {
    let url: URL
    let name: String
    let isRemovable: Bool
    let isEjectable: Bool
    let isNetwork: Bool
    let totalBytes: Int64?
    let availableBytes: Int64?
    var format: String? = nil // «NTFS», «APFS»… (`DiskInfo`)
    var isReadOnly = false

    var id: URL { url }
    var canEject: Bool { isNetwork || isEjectable }
    var symbol: String { isNetwork ? "network" : isRemovable || isEjectable ? "externaldrive.fill" : "internaldrive.fill" }
    var usedFraction: Double? {
        guard let totalBytes, let availableBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(totalBytes - availableBytes) / Double(totalBytes)))
    }
    /// Como Windows: en rojo cuando queda menos del 10 %.
    var isAlmostFull: Bool { (usedFraction ?? 0) > 0.9 }

    /// `urls`: solo en pruebas; por defecto, lo que da macOS.
    static func mounted(urls: [URL]? = nil) -> [HomeVolume] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
                                         .volumeIsLocalKey, .volumeTotalCapacityKey]
        return (urls ?? FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                      options: [.skipHiddenVolumes]) ?? []).compactMap { url in
            guard MountedDisks.isMounted(url), let values = try? url.resourceValues(forKeys: keys) else { return nil }
            let format = DiskInfo.format(at: url)
            return HomeVolume(url: url, name: values.volumeName ?? url.lastPathComponent,
                              isRemovable: values.volumeIsRemovable ?? false,
                              isEjectable: MountedDisks.canEject(path: url.path, isEjectable: values.volumeIsEjectable ?? false,
                                                                 isRemovable: values.volumeIsRemovable ?? false,
                                                                 isExternal: MountedDisks.isExternal(url)),
                              isNetwork: values.volumeIsLocal == false,
                              totalBytes: values.volumeTotalCapacity.map(Int64.init),
                              availableBytes: VolumeSpace.available(at: url),
                              format: format?.name, isReadOnly: format?.isReadOnly == true && url.path != "/")
        }
    }
}

/// Discos conectados, comunes a todas las ventanas. Se leen fuera del hilo principal (un disco de
/// red caído puede tardar) y solo se publican si cambian.
@MainActor
final class HomeVolumes: ObservableObject {
    static let shared = HomeVolumes()
    @Published private(set) var volumes: [HomeVolume] = []
    private var observers: [NSObjectProtocol] = []

    private init() {
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in HomeVolumes.shared.refresh() }
            })
        }
    }

    func refresh() {
        Task {
            let found = await BackgroundWork.run { HomeVolume.mounted() }
            if found != volumes { volumes = found }
        }
    }

    func eject(_ volume: HomeVolume, browser: BrowserModel, operations: FileOperationManager) {
        if operations.operations.contains(where: { $0.finishedAt == nil }) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Transfers are still running")
            alert.informativeText = String(localized: "Disconnecting or ejecting now may interrupt a file operation using this volume.")
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: volume.isNetwork ? String(localized: "Disconnect Anyway") : String(localized: "Eject Anyway"))
            guard alert.runCentered() == .alertSecondButtonReturn else { return }
        }
        Task {
            do {
                if volume.isNetwork { try await FileManager.default.unmountVolume(at: volume.url, options: []) }
                else { try await VolumeEject.eject(volume.url) }
            } catch {
                browser.errorMessage = volume.isNetwork
                    ? String(localized: "Couldn’t disconnect \(volume.name): \(error.localizedDescription)")
                    : String(localized: "Couldn’t eject \(volume.name): \(VolumeEject.reason(error))")
            }
            refresh()
        }
    }
}

// MARK: - Página

struct HomePageView: View {
    @EnvironmentObject private var browser: BrowserModel
    @EnvironmentObject private var operations: FileOperationManager
    @ObservedObject private var disks = HomeVolumes.shared

    var body: some View {
        ScrollView {
            HomePageContent(favorites: browser.favorites, volumes: disks.volumes) { favorite in
                HomeTile(symbol: favorite.icon, name: favorite.title,
                         detail: (favorite.url.path as NSString).abbreviatingWithTildeInPath) { browser.navigateToFavorite(favorite.url) }
                    .modifier(HomeTileActions(url: favorite.url))
                    .contextMenu {
                        openItems(favorite.url)
                        Divider()
                        if !favorite.isBuiltIn {
                            Button("Remove from Favorites", role: .destructive) { browser.removeFavorite(favorite.url) }
                        }
                        Button("Edit Favorites…") { SettingsOpener.open(tab: "favorites", page: "") }
                    }
            } disk: { volume in
                HomeDiskTile(volume: volume, open: { browser.navigate(to: volume.url) },
                             eject: { disks.eject(volume, browser: browser, operations: operations) })
                    .modifier(HomeTileActions(url: volume.url))
                    .contextMenu {
                        openItems(volume.url)
                        DiskInfoButton(url: volume.url, browser: browser)
                        if volume.canEject {
                            Divider()
                            Button(volume.isNetwork ? String(localized: "Disconnect \(volume.name)") : String(localized: "Eject \(volume.name)")) {
                                disks.eject(volume, browser: browser, operations: operations)
                            }
                        }
                    }
            }
            .padding(20)
            WindowsHomeSections() // Fork: carpetas frecuentes y archivos recientes, como el Inicio de Windows 11
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { disks.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: DiskSpaceWatch.didChange)) { _ in disks.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            disks.refresh() // el espacio libre pudo cambiar
        }
    }

    @ViewBuilder
    private func openItems(_ url: URL) -> some View {
        Button("Open in New Tab") { browser.newTab(at: url) }
        Button("Open in New Window") { WindowService.open(at: url) }
    }
}

/// Botón central y soltar archivos encima, igual que en la lista y la barra lateral.
private struct HomeTileActions: ViewModifier {
    @EnvironmentObject private var browser: BrowserModel
    @EnvironmentObject private var operations: FileOperationManager
    let url: URL
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: targeted ? 2 : 0).allowsHitTesting(false))
            .onMiddleClick { if let item = FileItem.load(url) { MiddleClick.itemClicked(item, in: browser) } }
            .instantFileDrop(destination: url, perform: drop, isTargeted: { targeted = $0 })
    }

    private func drop(_ urls: [URL]) {
        let move = !DragCopy.isCopy(urls, to: url)
        let target = url.standardizedFileURL
        let sources = urls.filter {
            $0.standardizedFileURL != target && (!move || $0.standardizedFileURL.deletingLastPathComponent() != target)
        }
        guard !sources.isEmpty else { return }
        Task { await browser.transfer(sources: sources, destination: url, move: move, operations: operations) }
    }
}

/// Las dos secciones con su cuadrícula (la usan la página y la vista previa de Ajustes).
struct HomePageContent<Favorite: View, Disk: View>: View {
    let favorites: [FavoriteLocation]
    let volumes: [HomeVolume]
    @ViewBuilder let favorite: (FavoriteLocation) -> Favorite
    @ViewBuilder let disk: (HomeVolume) -> Disk
    @AppStorage(HomePage.showsFavoritesKey) private var showsFavorites = true
    @AppStorage(HomePage.showsDisksKey) private var showsDisks = true
    @AppStorage(HomePage.tileWidthKey) private var tileWidth = HomePage.defaultTileWidth

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: tileWidth, maximum: tileWidth * 1.5), spacing: 10)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if showsFavorites {
                section("Favorites", "star.fill") { ForEach(favorites) { favorite($0) } }
            }
            if showsDisks {
                section("Disks and Drives", "internaldrive.fill") { ForEach(volumes) { disk($0) } }
            }
            if !showsFavorites && !showsDisks {
                Text("Nothing to show: turn on favorites or disks in Settings → Startup → This Mac.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, _ symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.headline)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10, content: content)
        }
    }
}

struct HomeTile: View {
    let symbol: String
    let name: String
    let detail: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                HomeTileIcon(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).lineLimit(1)
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .buttonStyle(HomeTileButtonStyle())
    }
}

struct HomeDiskTile: View {
    let volume: HomeVolume
    let open: () -> Void
    let eject: () -> Void
    @AppStorage(DiskInfo.key) private var showsInfo = false
    @ObservedObject private var ejecting = EjectingDisks.shared

    private func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                HomeTileIcon(symbol: DiskIcons.symbol(for: volume.url, default: volume.symbol)) // Fork: icono elegido
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: volume.name).lineLimit(1)
                        .padding(.trailing, volume.canEject ? 22 : 0)
                    if let used = volume.usedFraction {
                        VolumeUsageBar(fraction: used, color: volume.isAlmostFull ? .red : .accentColor)
                    }
                    if let free = volume.availableBytes, let total = volume.totalBytes {
                        Text("\(format(free)) free of \(format(total))")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if showsInfo, let name = volume.format { // Fork: formato a la vista
                        HStack(spacing: 4) {
                            Text(verbatim: name)
                            if volume.isReadOnly { Text(verbatim: "·"); Label("Read only", systemImage: "lock.fill").foregroundStyle(.orange) }
                        }
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(HomeTileButtonStyle())
        .overlay(alignment: .topTrailing) {
            if volume.canEject {
                Button(action: eject) {
                    Image(systemName: ejecting.contains(volume.url) ? "hourglass" : "eject.fill").font(.caption).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(ejecting.contains(volume.url))
                .foregroundStyle(.secondary)
                .padding(6)
                .help(volume.isNetwork ? Text("Disconnect \(volume.name)") : Text("Eject \(volume.name)"))
            }
        }
    }
}

private struct HomeTileIcon: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20))
            .foregroundStyle(Color.accentColor)
            .frame(width: 40, height: 40)
            .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct HomeTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration) }

    private struct Tile: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0.035),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Fila «Este Mac» arriba de la barra lateral.
struct HomeSidebarRow: View {
    @EnvironmentObject private var browser: BrowserModel
    @AppStorage(HomePage.sidebarKey) private var shows = false

    var body: some View {
        if shows {
            Button { browser.navigate(to: HomePage.url) } label: {
                Label("This Mac", systemImage: HomePage.symbol).lineLimit(1)
            }
            .buttonStyle(SidebarRowButtonStyle(isCurrent: browser.currentURL.path == HomePage.url.path))
            .contextMenu {
                Button("Open in New Tab") { browser.newTab(at: HomePage.url) }
                Button("Open in New Window") { WindowService.open(at: HomePage.url) }
            }
        }
    }
}

// MARK: - Ajustes → Inicio → Este Mac

struct HomePageSection: View {
    @AppStorage(BehaviorSettings.newTabFolderKey) private var newTabFolder = ""
    @AppStorage(HomePage.sidebarKey) private var showsInSidebar = false
    @AppStorage(HomePage.showsFavoritesKey) private var showsFavorites = true
    @AppStorage(HomePage.showsDisksKey) private var showsDisks = true
    @AppStorage(HomePage.tileWidthKey) private var tileWidth = HomePage.defaultTileWidth

    private let sampleFavorites = [("house", "Inicio"), ("arrow.down.circle", "Descargas"), ("doc", "Documentos")].map {
        FavoriteLocation(url: URL(filePath: "/\($0.1)"), title: $0.1, icon: $0.0, isBuiltIn: true)
    }
    private let sampleVolumes = [
        HomeVolume(url: URL(filePath: "/"), name: "Macintosh HD", isRemovable: false, isEjectable: false, isNetwork: false,
                   totalBytes: 1_000_000_000_000, availableBytes: 420_000_000_000, format: "APFS"),
        HomeVolume(url: URL(filePath: "/Volumes/USB"), name: "USB", isRemovable: true, isEjectable: true, isNetwork: false,
                   totalBytes: 64_000_000_000, availableBytes: 3_000_000_000, format: "NTFS", isReadOnly: true)
    ]

    @AppStorage(PageTopBar.key) private var hidesTopBar = false // Fork
    @AppStorage(PageToolbar.key) private var hidesFolderButtons = false // Fork

    var body: some View {
        Section("This Mac") {
            Text("A page with your favorites and disks, like “This PC” in Windows.")
                .font(.caption).foregroundStyle(.secondary)
            SettingsPreviewBox(title: "Preview: the “This Mac” page") {
                HomePageContent(favorites: sampleFavorites, volumes: sampleVolumes) {
                    HomeTile(symbol: $0.icon, name: $0.title, detail: "~/\($0.title)") {}
                } disk: {
                    HomeDiskTile(volume: $0, open: {}, eject: {})
                }
                .allowsHitTesting(false)
            }
            Toggle(isOn: $showsFavorites) { Label("Show favorites", systemImage: "star") }
            Toggle(isOn: $showsDisks) { Label("Show disks", systemImage: "internaldrive") }
            Toggle(isOn: $hidesTopBar) { // Fork
                Label("Without path and search bar", systemImage: "rectangle.topthird.inset.filled")
                Text("“This Mac” is not a folder: the arrows, the path and “Search by file name” do nothing there. Off: they are shown, as before.")
            }
            Toggle(isOn: $hidesFolderButtons) { // Fork
                Label("Without folder buttons at the top", systemImage: "eye.slash")
                Text("On “This Mac”, Network and AirDrop the Hidden files, Refresh and Terminal buttons do nothing, so they are not shown. Off: they are always shown, as before.")
            }
            HStack(spacing: 6) { // vista previa
                ForEach(["rectangle.split.2x1", "terminal", "eye", "arrow.clockwise", "macwindow.badge.plus"], id: \.self) { symbol in
                    let folderOnly = ["terminal", "eye", "arrow.clockwise"].contains(symbol)
                    Image(systemName: symbol).frame(width: 26, height: 22)
                        .opacity(hidesFolderButtons && folderOnly ? 0.15 : 1)
                        .overlay { if hidesFolderButtons && folderOnly { Image(systemName: "line.diagonal").foregroundStyle(.red) } }
                }
            }
            .padding(6).background(Color.secondary.opacity(0.1), in: Capsule())
            .frame(maxWidth: .infinity).accessibilityHidden(true)
            LabeledContent {
                Slider(value: $tileWidth, in: 160...360, step: 20).frame(width: 200)
            } label: { Label("Tile width", systemImage: "arrow.left.and.right") }
            Toggle(isOn: $showsInSidebar) {
                Label("Show “This Mac” in the sidebar", systemImage: "sidebar.left")
                Text("First row, above Favorites.")
            }
        }
        Section("When to Open It") {
            FolderChoicePicker(title: "New tab opens", symbol: "plus.square.on.square", emptyLabel: "The current folder", value: $newTabFolder)
            NewWindowFolderPicker()
        }
    }
}

struct NewWindowFolderPicker: View {
    @AppStorage(HomePage.newWindowKey) private var newWindowFolder = ""
    var body: some View {
        FolderChoicePicker(title: "New window opens", symbol: "macwindow.badge.plus", emptyLabel: "The current folder", value: $newWindowFolder)
    }
}
