import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork: filtros del Explorador de Windows 11 (los de las cabeceras de columna en «Detalles»):
/// por tipo, fecha de modificación y tamaño, con las mismas categorías de Windows. Dentro de un
/// grupo se suman (imágenes **o** vídeos); entre grupos, todos a la vez. Se quitan al cambiar de
/// carpeta, como en Windows. También los usa la búsqueda escrita (`tipo:imagen fecha:hoy`).
struct FileFilter: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case folder, picture, video, music, document, archive, application, other
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .folder: "Folders"
            case .picture: "Pictures"
            case .video: "Videos"
            case .music: "Music"
            case .document: "Documents"
            case .archive: "Compressed"
            case .application: "Applications"
            case .other: "Other"
            }
        }
    }

    enum DateRange: String, CaseIterable, Identifiable {
        case today, yesterday, thisWeek, lastWeek, thisMonth, thisYear, older
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .today: "Today"
            case .yesterday: "Yesterday"
            case .thisWeek: "Earlier this week"
            case .lastWeek: "Last week"
            case .thisMonth: "Earlier this month"
            case .thisYear: "Earlier this year"
            case .older: "A long time ago"
            }
        }
    }

    /// Categorías de tamaño de Windows.
    enum SizeRange: String, CaseIterable, Identifiable {
        case empty, tiny, small, medium, large, huge, gigantic
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .empty: "Empty (0 KB)"
            case .tiny: "Tiny (0 – 16 KB)"
            case .small: "Small (16 KB – 1 MB)"
            case .medium: "Medium (1 – 128 MB)"
            case .large: "Large (128 MB – 1 GB)"
            case .huge: "Huge (1 – 4 GB)"
            case .gigantic: "Gigantic (> 4 GB)"
            }
        }
        var bounds: ClosedRange<Int64> {
            let kb: Int64 = 1024, mb = kb * 1024, gb = mb * 1024
            switch self {
            case .empty: return 0...0
            case .tiny: return 1...(16 * kb)
            case .small: return (16 * kb + 1)...mb
            case .medium: return (mb + 1)...(128 * mb)
            case .large: return (128 * mb + 1)...gb
            case .huge: return (gb + 1)...(4 * gb)
            case .gigantic: return (4 * gb + 1)...Int64.max
            }
        }
    }

    var kinds: Set<Kind> = []
    var dates: Set<DateRange> = []
    var sizes: Set<SizeRange> = []
    var extensions: Set<String> = []
    var minBytes: Int64?
    var maxBytes: Int64?

    var isActive: Bool { !kinds.isEmpty || !dates.isEmpty || !sizes.isEmpty || !extensions.isEmpty || minBytes != nil || maxBytes != nil }

    static func kind(of item: FileItem) -> Kind {
        if item.isDirectory && !item.isPackage { return .folder }
        let type = item.contentType ?? UTType(filenameExtension: item.url.pathExtension)
        guard let type else { return .other }
        if type.conforms(to: .application) || type.conforms(to: .applicationBundle) { return .application }
        if type.conforms(to: .image) { return .picture }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .music }
        if type.conforms(to: .archive) || ArchiveService.isArchive(item.url) { return .archive }
        let docs: [UTType] = [.pdf, .text, .presentation, .spreadsheet, .rtf, .sourceCode]
        if docs.contains(where: type.conforms) || ["doc", "docx", "odt", "pages", "numbers", "key"].contains(item.url.pathExtension.lowercased()) { return .document }
        return .other
    }

    static func dateRange(of date: Date, now: Date = Date(), calendar: Calendar = .current) -> DateRange {
        if date > now || calendar.isDate(date, inSameDayAs: now) { return .today } // una fecha futura (reloj mal puesto) no es «hace mucho»
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return .yesterday }
        if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) { return .thisWeek }
        if let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now), calendar.isDate(date, equalTo: lastWeek, toGranularity: .weekOfYear) { return .lastWeek }
        if calendar.isDate(date, equalTo: now, toGranularity: .month) { return .thisMonth }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return .thisYear }
        return .older
    }

    func matches(_ item: FileItem, now: Date = Date()) -> Bool {
        if !kinds.isEmpty && !kinds.contains(Self.kind(of: item)) { return false }
        if !dates.isEmpty {
            guard let modified = item.modified, dates.contains(Self.dateRange(of: modified, now: now)) else { return false }
        }
        let isFolder = item.isDirectory && !item.isPackage
        if !sizes.isEmpty {
            guard !isFolder, sizes.contains(where: { $0.bounds.contains(item.size) }) else { return false }
        }
        if !extensions.isEmpty && !extensions.contains(item.url.pathExtension.lowercased()) { return false }
        if let minBytes, isFolder || item.size < minBytes { return false }
        if let maxBytes, isFolder || item.size > maxBytes { return false }
        return true
    }
}

@MainActor
enum WindowsFilter {
    static let key = "windows.filters"

    private final class State {
        var filter = FileFilter()
        var cacheInput: Int? // huella de toda la lista (nombres, tamaños, fechas): cualquier cambio la invalida
        var cacheFilter = FileFilter()
        var cacheGroup = GroupField.none
        var cacheResult: [FileItem] = []
    }
    private static let states = NSMapTable<BrowserModel, State>.weakToStrongObjects()

    private static func state(_ browser: BrowserModel) -> State {
        if let s = states.object(forKey: browser) { return s }
        let s = State(); states.setObject(s, forKey: browser); return s
    }

    static func filter(of browser: BrowserModel) -> FileFilter { state(browser).filter }

    static func set(_ filter: FileFilter, on browser: BrowserModel) {
        state(browser).filter = filter
        browser.objectWillChange.send()
    }

    /// Enganche de `BrowserModel.displayedItems`.
    static func apply(_ items: [FileItem], for browser: BrowserModel) -> [FileItem] {
        let s = state(browser)
        let group = WindowsGroups.field(for: browser)
        guard s.filter.isActive || group != .none else { return items }
        let signature = items.hashValue
        if let cached = s.cacheInput, cached == signature, s.cacheFilter == s.filter, s.cacheGroup == group { return s.cacheResult }
        let now = Date()
        let filtered = s.filter.isActive ? items.filter { s.filter.matches($0, now: now) } : items
        s.cacheResult = WindowsGroups.ordered(filtered, by: group, now: now)
        s.cacheInput = signature
        s.cacheFilter = s.filter
        s.cacheGroup = group
        return s.cacheResult
    }

    /// Windows quita los filtros al cambiar de carpeta.
    static func clear(_ browser: BrowserModel) {
        guard state(browser).filter.isActive else { return }
        set(FileFilter(), on: browser)
    }
}

// MARK: - Búsqueda escrita (como la de Windows)

/// `tipo:imagen`, `kind:picture`, `ext:pdf`, `tamaño:>10MB`, `size:grande`, `fecha:hoy`, `date:yesterday`.
/// Lo que no es `clave:valor` se busca en el nombre.
enum WindowsSearch {
    static let key = "windows.searchSyntax"

    struct Parsed: Equatable {
        var text: String
        var filter: FileFilter
    }

    static func parse(_ raw: String, enabled: Bool = UserDefaults.standard.bool(forKey: key)) -> Parsed {
        guard enabled else { return Parsed(text: raw, filter: FileFilter()) }
        var words: [String] = []
        var filter = FileFilter()
        for token in raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            guard let colon = token.firstIndex(of: ":"), colon != token.startIndex else { words.append(token); continue }
            let name = token[..<colon].lowercased().folding(options: .diacriticInsensitive, locale: nil)
            let value = token[token.index(after: colon)...].lowercased().folding(options: .diacriticInsensitive, locale: nil)
            guard !value.isEmpty else { words.append(token); continue }
            switch name {
            case "tipo", "kind", "type", "clase":
                if let kind = kinds[value] { filter.kinds.insert(kind) } else { filter.extensions.insert(value.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
            case "ext", "extension":
                filter.extensions.insert(value.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
            case "fecha", "date", "modificado", "datemodified", "modified":
                if let date = dates[value] { filter.dates.insert(date) } else { words.append(token) }
            case "tamano", "size":
                if let size = sizes[value] { filter.sizes.insert(size) }
                else if let (op, bytes) = comparison(value) {
                    if op == ">" { filter.minBytes = bytes } else if op == "<" { filter.maxBytes = bytes } else { filter.minBytes = bytes; filter.maxBytes = bytes }
                } else { words.append(token) }
            case "nombre", "name":
                words.append(String(token[token.index(after: colon)...]))
            default:
                words.append(token)
            }
        }
        return Parsed(text: words.joined(separator: " "), filter: filter)
    }

    static let kinds: [String: FileFilter.Kind] = [
        "carpeta": .folder, "folder": .folder, "imagen": .picture, "foto": .picture, "picture": .picture, "image": .picture,
        "video": .video, "pelicula": .video, "movie": .video, "musica": .music, "audio": .music, "music": .music,
        "documento": .document, "document": .document, "doc": .document, "comprimido": .archive, "zip": .archive,
        "archive": .archive, "app": .application, "aplicacion": .application, "programa": .application, "program": .application,
    ]
    static let dates: [String: FileFilter.DateRange] = [
        "hoy": .today, "today": .today, "ayer": .yesterday, "yesterday": .yesterday, "semana": .thisWeek, "thisweek": .thisWeek,
        "semanapasada": .lastWeek, "lastweek": .lastWeek, "mes": .thisMonth, "thismonth": .thisMonth, "ano": .thisYear,
        "año": .thisYear, "thisyear": .thisYear, "antiguo": .older, "older": .older,
    ]
    static let sizes: [String: FileFilter.SizeRange] = [
        "vacio": .empty, "empty": .empty, "diminuto": .tiny, "tiny": .tiny, "pequeno": .small, "small": .small,
        "mediano": .medium, "medium": .medium, "grande": .large, "large": .large, "enorme": .huge, "huge": .huge,
        "gigantesco": .gigantic, "gigantic": .gigantic,
    ]

    /// `>10mb`, `<500kb`, `=1gb`, `2gb` (= «mayor que»).
    static func comparison(_ value: String) -> (Character, Int64)? {
        var text = Substring(value)
        var op: Character = ">"
        if let first = text.first, "<>=".contains(first) { op = first; text = text.dropFirst() }
        let units: [(String, Double)] = [("gb", 1_073_741_824), ("mb", 1_048_576), ("kb", 1024), ("b", 1)]
        for (unit, factor) in units where text.hasSuffix(unit) {
            guard let number = Double(text.dropLast(unit.count).replacingOccurrences(of: ",", with: ".")) else { return nil }
            return bytes(number * factor).map { (op, $0) }
        }
        guard let number = Double(text) else { return nil }
        return bytes(number).map { (op, $0) }
    }

    /// `Int64(_:)` cierra la app con infinito, «nan» o números que no caben («tamaño:>99999999999gb»).
    private static func bytes(_ value: Double) -> Int64? {
        value.isNaN ? nil : value >= 9e18 ? .max : value <= 0 ? 0 : Int64(value)
    }
}

// MARK: - Botones «Ver», «Ordenar» y «Filtrar» (barra de comandos de Windows 11)

struct WindowsCommandMenus: View {
    @ObservedObject var browser: BrowserModel
    @AppStorage("toolbar.windowsMenus") private var shows = false
    @AppStorage("toolbar.windowsViewButton") private var showsViewButton = true
    @AppStorage(WindowsFilter.key) private var filtersOn = false
    @ObservedObject private var store = FolderViewStore.shared
    @AppStorage("previewPane.visible") private var previewVisible = true

    var body: some View {
        if shows && !HomePage.isHome(browser.currentURL) {
            if showsViewButton { viewMenu } // Fork: lo mismo está en el menú Ventana y en el clic derecho
            sortMenu
            if filtersOn { filterMenu }
        }
    }

    private var iconSize: Double { WindowsFolderViews.effectiveIconSize(for: browser) }

    private var viewMenu: some View {
        Menu {
            Section("Layout") {
                ForEach(presets, id: \.1) { title, size in
                    Button { browser.viewMode = .icons; WindowsFolderViews.setIconSize(size, for: browser) } label: {
                        check(browser.viewMode == .icons && abs(iconSize - size) < 12, title)
                    }
                }
                Button { browser.viewMode = .compact } label: { check(browser.viewMode == .compact, "List") }
                Button { browser.viewMode = .list } label: { check(browser.viewMode == .list, "Details") }
            }
            Section("Show") {
                Button { browser.toggleHiddenFiles() } label: { check(browser.showsHiddenFiles, "Hidden items") }
                Button { SystemFiles.toggleShown() } label: { check(!SystemFiles.isOn(), "Protected system files") } // Fork: como Windows
                Button { previewVisible.toggle() } label: { check(previewVisible, "Preview pane") }
                Menu("Columns") {
                    Toggle("Kind", isOn: $browser.showsKindColumn)
                    Toggle("Size", isOn: $browser.showsSizeColumn)
                    Toggle("Date Modified", isOn: $browser.showsModifiedColumn)
                }
            }
            if WindowsFolderViews.isOn() {
                Section("Folder options") {
                    Button("Apply this view to subfolders") { WindowsFolderViews.applyToSubfolders(from: browser) }
                    Button("Apply to all \(String(localized: kindName)) folders") { WindowsFolderViews.applyToAllOfKind(from: browser) }
                    Button("Reset this folder") { WindowsFolderViews.resetFolder(browser) }
                        .disabled(!WindowsFolderViews.hasOwnView(browser))
                    Button("Folder view settings…") { SettingsOpener.open(tab: "files", page: "windows") }
                }
            }
        } label: {
            FreeloaderToolbarIcon(systemName: browser.viewMode == .list ? "list.bullet" : browser.viewMode == .compact ? "list.dash" : "square.grid.2x2")
        }
        .menuIndicator(.hidden)
        .help("View")
        .hoverLift()
    }

    private var kindName: String.LocalizationValue {
        switch WindowsFolderViews.kind(of: browser.currentURL) {
        case .general: "General items"
        case .documents: "Documents"
        case .pictures: "Pictures"
        case .music: "Music"
        case .videos: "Videos"
        case .applications: "Applications"
        }
    }

    private var presets: [(LocalizedStringKey, Double)] {
        [("Extra large icons", 128), ("Large icons", 96), ("Medium icons", 64), ("Small icons", 40)]
    }

    private var sortMenu: some View {
        Menu {
            ForEach(SortField.allCases) { field in
                Button { sort(field, ascending: browser.sortCriteria.first?.ascending ?? true) } label: {
                    check(browser.sortCriteria.first?.field == field, LocalizedStringKey(field.rawValue))
                }
            }
            Divider()
            if UserDefaults.standard.bool(forKey: WindowsGroups.key) { WindowsGroupSubmenu(browser: browser); Divider() }
            Button { sort(browser.sortCriteria.first?.field ?? .name, ascending: true) } label: { check(browser.sortCriteria.first?.ascending != false, "Ascending") }
            Button { sort(browser.sortCriteria.first?.field ?? .name, ascending: false) } label: { check(browser.sortCriteria.first?.ascending == false, "Descending") }
        } label: {
            FreeloaderToolbarIcon(systemName: "arrow.up.arrow.down")
        }
        .menuIndicator(.hidden)
        .help("Sort")
        .hoverLift()
    }

    private func sort(_ field: SortField, ascending: Bool) {
        browser.sortCriteria = [SortCriterion(field: field, ascending: ascending)]
        browser.sortedAgain()
    }

    private var filterMenu: some View {
        let filter = WindowsFilter.filter(of: browser)
        return Menu {
            Section("Type") {
                ForEach(FileFilter.Kind.allCases) { kind in
                    Button { toggle(\.kinds, kind) } label: { check(filter.kinds.contains(kind), kind.title) }
                }
            }
            Section("Date modified") {
                ForEach(FileFilter.DateRange.allCases) { range in
                    Button { toggle(\.dates, range) } label: { check(filter.dates.contains(range), range.title) }
                }
            }
            Section("Size") {
                ForEach(FileFilter.SizeRange.allCases) { range in
                    Button { toggle(\.sizes, range) } label: { check(filter.sizes.contains(range), range.title) }
                }
            }
            Divider()
            Button("Clear filters") { WindowsFilter.set(FileFilter(), on: browser) }.disabled(!filter.isActive)
        } label: {
            FreeloaderToolbarIcon(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
                                  isActive: filter.isActive)
        }
        .menuIndicator(.hidden)
        .help("Filter")
        .hoverLift()
    }

    private func toggle<T: Hashable>(_ path: WritableKeyPath<FileFilter, Set<T>>, _ value: T) {
        var filter = WindowsFilter.filter(of: browser)
        if filter[keyPath: path].contains(value) { filter[keyPath: path].remove(value) } else { filter[keyPath: path].insert(value) }
        WindowsFilter.set(filter, on: browser)
    }

    @ViewBuilder
    private func check(_ on: Bool, _ title: LocalizedStringKey) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// «Ordenar por ▸» del clic derecho (Windows): campo, ascendente/descendente.
struct WindowsSortSubmenu: View {
    @ObservedObject var browser: BrowserModel

    var body: some View {
        Menu("Sort by") {
            ForEach(SortField.allCases) { field in
                Button { set(field, browser.sortCriteria.first?.ascending ?? true) } label: {
                    if browser.sortCriteria.first?.field == field { Label(LocalizedStringKey(field.rawValue), systemImage: "checkmark") } else { Text(LocalizedStringKey(field.rawValue)) }
                }
            }
            Divider()
            Button { set(browser.sortCriteria.first?.field ?? .name, true) } label: {
                if browser.sortCriteria.first?.ascending != false { Label("Ascending", systemImage: "checkmark") } else { Text("Ascending") }
            }
            Button { set(browser.sortCriteria.first?.field ?? .name, false) } label: {
                if browser.sortCriteria.first?.ascending == false { Label("Descending", systemImage: "checkmark") } else { Text("Descending") }
            }
        }
    }

    private func set(_ field: SortField, _ ascending: Bool) {
        browser.sortCriteria = [SortCriterion(field: field, ascending: ascending)]
        browser.sortedAgain()
    }
}

// MARK: - Agrupar por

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
