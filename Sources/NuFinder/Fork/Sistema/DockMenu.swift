import AppKit
import SwiftUI

/// Fork: opciones propias al hacer clic derecho en el icono del Dock. Lo demás de ese menú
/// (Opciones, Ocultar, Salir…) lo pone macOS. Cada clic abre una ventana nueva, sin tocar las que hay.
/// Todo apagado = original (sin opciones propias).
enum DockMenuSettings {
    static let newWindowKey = "dockMenu.newWindow"
    static let homeKey = "dockMenu.home"
    static let favoritesKey = "dockMenu.favorites"
    static let disksKey = "dockMenu.disks"
    static let recentsKey = "dockMenu.recents"

    struct Entry: Equatable {
        var title: String
        var url: URL? // nil = título de grupo
        var symbol: String?
    }

    /// Los grupos del menú, en orden. `nil` en la carpeta de una ventana nueva = la de Ajustes.
    static func groups(defaults: UserDefaults = .standard, newWindow: URL, favorites: () -> [Entry],
                       disks: () -> [Entry], recents: () -> [Entry]) -> [[Entry]] {
        var groups: [[Entry]] = []
        var first: [Entry] = []
        if defaults.bool(forKey: newWindowKey) {
            first.append(Entry(title: String(localized: "New Window"), url: newWindow, symbol: "macwindow.badge.plus"))
        }
        if defaults.bool(forKey: homeKey) {
            first.append(Entry(title: String(localized: "This Mac"), url: HomePage.url, symbol: "desktopcomputer"))
        }
        if !first.isEmpty { groups.append(first) }
        func add(_ key: String, _ title: String, _ entries: () -> [Entry]) {
            guard defaults.bool(forKey: key) else { return }
            let found = entries()
            if !found.isEmpty { groups.append([Entry(title: title)] + found) }
        }
        add(favoritesKey, String(localized: "Favorites"), favorites)
        add(disksKey, String(localized: "Disks"), disks)
        add(recentsKey, String(localized: "Recent Folders"), recents)
        return groups
    }
}

@MainActor
final class DockMenu: NSObject {
    static let shared = DockMenu()

    /// Lo que hace cada opción. Las pruebas lo sustituyen.
    var opener: (URL) -> Void = { url in
        WindowService.open(at: url)
        NSApp.activate(ignoringOtherApps: true)
    }

    func menu(_ groups: [[DockMenuSettings.Entry]]) -> NSMenu? {
        guard !groups.isEmpty else { return nil }
        let menu = NSMenu()
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for entry in group {
                let item = NSMenuItem(title: entry.title, action: entry.url == nil ? nil : #selector(open(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.url
                item.isEnabled = entry.url != nil
                item.indentationLevel = group.first?.url == nil && entry.url != nil ? 1 : 0
                item.image = entry.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                menu.addItem(item)
            }
        }
        return menu
    }

    @objc func open(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { opener(url) }
    }

    func current() -> NSMenu? {
        let browser = KeyWindowFocus.shared.windowBrowser
            ?? BrowserModel(initialURL: FileManager.default.homeDirectoryForCurrentUser, restoresSession: false)
        return menu(DockMenuSettings.groups(
            newWindow: BehaviorSettings.startURL() ?? FileManager.default.homeDirectoryForCurrentUser,
            favorites: { browser.favorites.map { .init(title: $0.title, url: $0.url, symbol: $0.icon) } },
            disks: {
                HomeVolume.mounted().filter { $0.url.path != "/" }
                    .map { .init(title: $0.name, url: $0.url, symbol: $0.symbol) }
            },
            recents: {
                browser.recentLocations.prefix(5)
                    .map { .init(title: FolderDisplayName.name(for: $0), url: $0, symbol: "clock") }
            }))
    }
}

extension AppDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.shared.current() }
}

struct DockMenuSection: View {
    @AppStorage(DockMenuSettings.newWindowKey) private var newWindow = false
    @AppStorage(DockMenuSettings.homeKey) private var home = false
    @AppStorage(DockMenuSettings.favoritesKey) private var favorites = false
    @AppStorage(DockMenuSettings.disksKey) private var disks = false
    @AppStorage(DockMenuSettings.recentsKey) private var recents = false

    var body: some View {
        Section("Dock Menu") {
            Text("Right-click the Explorer icon in the Dock. Each option opens a new window. The rest of that menu belongs to macOS.")
                .font(.caption).foregroundStyle(.secondary)
            SettingsPreviewBox(title: "Preview") {
                VStack(alignment: .leading, spacing: 3) {
                    if newWindow { Label("New Window", systemImage: "macwindow.badge.plus") }
                    if home { Label("This Mac", systemImage: "desktopcomputer") }
                    group(favorites, "Favorites", "Downloads", "arrow.down.circle")
                    group(disks, "Disks", "HDD 1TB", "externaldrive.fill")
                    group(recents, "Recent Folders", "Fotos", "clock")
                    Divider()
                    Text("Options, Hide, Quit (macOS)").foregroundStyle(.secondary)
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            Toggle(isOn: $newWindow) { Label("New Window", systemImage: "macwindow.badge.plus") }
            Toggle(isOn: $home) { Label("This Mac", systemImage: "desktopcomputer") }
            Toggle(isOn: $favorites) { Label("Favorites", systemImage: "star") }
            Toggle(isOn: $disks) { Label("Disks", systemImage: "externaldrive") }
            Toggle(isOn: $recents) {
                Label("Recent Folders", systemImage: "clock")
                Text("Folder names can be seen when you share your screen.")
            }
        }
    }

    @ViewBuilder
    private func group(_ on: Bool, _ title: LocalizedStringKey, _ sample: String, _ symbol: String) -> some View {
        if on {
            Divider()
            Text(title).foregroundStyle(.secondary)
            Label { Text(verbatim: sample) } icon: { Image(systemName: symbol) }.padding(.leading, 10)
        }
    }
}
