import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork: «Agrupar por» de Windows (Nombre, Fecha de modificación, Tipo, Tamaño), guardado por
/// carpeta. Los elementos se ordenan por grupo (dentro de cada grupo, el orden elegido) y la vista
/// de iconos y la compacta muestran una cabecera por grupo. `windows.groupBy` apagado = original.
enum GroupField: String, CaseIterable, Identifiable {
    case none, name, modified, kind, size
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .none: "(None)"
        case .name: "Name"
        case .modified: "Date Modified"
        case .kind: "Kind"
        case .size: "Size"
        }
    }
}

struct FileGroup: Identifiable {
    let title: String
    let items: [FileItem]
    var id: String { title }
}

@MainActor
enum WindowsGroups {
    static let key = "windows.groupBy"
    static let folderKeyPrefix = "folderGroupBy."

    static func field(for browser: BrowserModel, _ defaults: UserDefaults = .standard) -> GroupField {
        guard defaults.bool(forKey: key), let folder = HomePage.folderOnly(browser.currentURL) else { return .none }
        return GroupField(rawValue: defaults.string(forKey: folderKeyPrefix + folder.standardizedFileURL.path) ?? "") ?? .none
    }

    static func set(_ field: GroupField, for browser: BrowserModel) {
        guard let folder = HomePage.folderOnly(browser.currentURL) else { return }
        let key = folderKeyPrefix + folder.standardizedFileURL.path
        if field == .none { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(field.rawValue, forKey: key) }
        browser.objectWillChange.send()
    }

    /// Grupo de un elemento: (orden del grupo, título).
    nonisolated static func group(of item: FileItem, by field: GroupField, now: Date = Date()) -> (Int, String) {
        switch field {
        case .none: return (0, "")
        case .name:
            let first = item.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).first.map(String.init)?.uppercased() ?? "#"
            if first >= "A" && first <= "H" { return (0, "A – H") }
            if first >= "I" && first <= "P" { return (1, "I – P") }
            if first >= "Q" && first <= "Z" { return (2, "Q – Z") }
            return (3, "0 – 9, #")
        case .modified:
            guard let modified = item.modified else { return (99, String(localized: "Unknown")) }
            let range = FileFilter.dateRange(of: modified, now: now)
            let index = FileFilter.DateRange.allCases.firstIndex(of: range) ?? 0
            return (index, String(localized: String.LocalizationValue(dateTitle(range))))
        case .kind:
            if item.isDirectory && !item.isPackage { return (0, String(localized: "Folders")) }
            return (1, item.kind)
        case .size:
            if item.isDirectory && !item.isPackage { return (0, String(localized: "Folders")) }
            let index = FileFilter.SizeRange.allCases.firstIndex { $0.bounds.contains(item.size) } ?? 0
            return (index + 1, String(localized: String.LocalizationValue(sizeTitle(FileFilter.SizeRange.allCases[index]))))
        }
    }

    nonisolated static func dateTitle(_ range: FileFilter.DateRange) -> String {
        switch range {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "Earlier this week"
        case .lastWeek: "Last week"
        case .thisMonth: "Earlier this month"
        case .thisYear: "Earlier this year"
        case .older: "A long time ago"
        }
    }

    nonisolated static func sizeTitle(_ range: FileFilter.SizeRange) -> String {
        switch range {
        case .empty: "Empty (0 KB)"
        case .tiny: "Tiny (0 – 16 KB)"
        case .small: "Small (16 KB – 1 MB)"
        case .medium: "Medium (1 – 128 MB)"
        case .large: "Large (128 MB – 1 GB)"
        case .huge: "Huge (1 – 4 GB)"
        case .gigantic: "Gigantic (> 4 GB)"
        }
    }

    /// Orden estable por grupo (dentro de cada grupo se respeta el orden que ya tenían).
    nonisolated static func ordered(_ items: [FileItem], by field: GroupField, now: Date = Date()) -> [FileItem] {
        guard field != .none else { return items }
        let keyed = items.enumerated().map { (group(of: $0.element, by: field, now: now), $0.offset, $0.element) }
        return keyed.sorted { a, b in
            if a.0.0 != b.0.0 { return a.0.0 < b.0.0 }
            if a.0.1 != b.0.1 { return a.0.1.localizedStandardCompare(b.0.1) == .orderedAscending }
            return a.1 < b.1
        }.map(\.2)
    }

    nonisolated static func groups(_ items: [FileItem], by field: GroupField, now: Date = Date()) -> [FileGroup] {
        guard field != .none else { return [FileGroup(title: "", items: items)] }
        var result: [FileGroup] = []
        var current: (String, [FileItem])?
        for item in items {
            let title = group(of: item, by: field, now: now).1
            if current?.0 == title { current?.1.append(item) } else {
                if let current { result.append(FileGroup(title: current.0, items: current.1)) }
                current = (title, [item])
            }
        }
        if let current { result.append(FileGroup(title: current.0, items: current.1)) }
        return result
    }
}

/// «Agrupar por ▸» (barra y clic derecho).
struct WindowsGroupSubmenu: View {
    @ObservedObject var browser: BrowserModel

    var body: some View {
        let current = WindowsGroups.field(for: browser)
        Menu("Group by") {
            ForEach(GroupField.allCases) { field in
                Button { WindowsGroups.set(field, for: browser) } label: {
                    if current == field { Label(field.title, systemImage: "checkmark") } else { Text(field.title) }
                }
            }
        }
    }
}

/// Cabecera de grupo (vista de iconos y compacta), como las de Windows.
struct FileGroupHeader: View {
    let group: FileGroup
    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: group.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
            Text(verbatim: "(\(group.items.count))").font(.caption).foregroundStyle(.secondary)
            Rectangle().fill(.separator).frame(height: 1)
        }
        .padding(.top, 6)
    }
}

/// Opciones de «Ver» de Windows con iconos: tamaños de iconos, Lista, Detalles, ocultos y archivos del sistema.
/// Las usan el clic derecho del espacio vacío («Ver ▸») y el menú Ventana de la barra de menús.
struct WindowsViewMenuItems: View {
    @ObservedObject var browser: BrowserModel

    static let sizes: [(LocalizedStringKey, Double, String)] = [
        ("Extra large icons", 128, "square.grid.2x2.fill"), ("Large icons", 96, "square.grid.2x2"),
        ("Medium icons", 64, "square.grid.3x3"), ("Small icons", 40, "square.grid.4x3.fill")]

    var body: some View {
        let size = WindowsFolderViews.effectiveIconSize(for: browser)
        ForEach(Self.sizes, id: \.1) { title, value, symbol in
            Button { browser.viewMode = .icons; WindowsFolderViews.setIconSize(value, for: browser); browser.objectWillChange.send() } label: {
                item(browser.viewMode == .icons && abs(size - value) < 12, title, symbol)
            }
        }
        Button { browser.viewMode = .compact } label: { item(browser.viewMode == .compact, "List", "list.dash") }
        Button { browser.viewMode = .list } label: { item(browser.viewMode == .list, "Details", "list.bullet.rectangle") }
        Divider()
        Button { browser.toggleHiddenFiles() } label: { item(browser.showsHiddenFiles, "Hidden items", "eye") }
        Button { SystemFiles.toggleShown() } label: { item(!SystemFiles.isOn(), "Protected system files", "gearshape") }
        Divider()
        SearchSubfoldersMenuItem(browser: { browser })
    }

    /// Icono de lo que hace; la opción activa lleva la marca.
    private func item(_ on: Bool, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Label(title, systemImage: on ? "checkmark" : symbol)
    }
}

/// «Ver ▸» del clic derecho en el espacio vacío, como Windows 11.
/// Sustituye a «Ver como» del autor solo con `windows.folderViews` encendido (apagado = original).
struct WindowsViewSubmenu: View {
    @ObservedObject var browser: BrowserModel
    static var sizes: [(LocalizedStringKey, Double)] { WindowsViewMenuItems.sizes.map { ($0.0, $0.1) } }

    var body: some View {
        Menu(String(localized: "View (context menu)", defaultValue: "View")) { WindowsViewMenuItems(browser: browser) }
    }
}
