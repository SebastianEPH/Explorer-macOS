import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Fork: vistas de carpeta como en Windows 11.
/// - Cada carpeta recuerda su vista, orden, columnas **y tamaño de iconos** (Windows guarda
///   «Iconos grandes» o «medianos» por carpeta).
/// - Una carpeta sin vista propia toma, por este orden: la regla de una carpeta superior con
///   «Aplicar a las subcarpetas»; la plantilla de su tipo («Imágenes», «Documentos»…: Windows
///   «Optimizar esta carpeta para…» / «Aplicar a las carpetas»); y si no, la vista por defecto.
/// - «Restablecer esta carpeta» y «Restablecer todas las carpetas».
/// `windows.folderViews` apagado = original (sin tamaño por carpeta; la carpeta sin vista
/// propia se queda con la vista que había).
enum FolderKind: String, CaseIterable, Identifiable, Codable {
    case general, documents, pictures, music, videos, applications // Fork: aplicaciones en iconos
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: "General items"
        case .documents: "Documents"
        case .pictures: "Pictures"
        case .music: "Music"
        case .videos: "Videos"
        case .applications: "Applications"
        }
    }

    var symbol: String {
        switch self {
        case .general: "folder"
        case .documents: "doc.text"
        case .pictures: "photo.on.rectangle"
        case .music: "music.note"
        case .videos: "film"
        case .applications: "square.grid.3x3"
        }
    }

    /// Lo que pone Windows de fábrica para cada tipo.
    var factoryView: (mode: FileViewMode, iconSize: Double?) {
        switch self {
        case .pictures, .videos: (.icons, 96)
        case .applications: (.icons, 64)
        case .general, .documents, .music: (.list, nil)
        }
    }
}

/// Plantilla o regla guardada: vista + tamaño de iconos.
struct FolderViewRule: Codable, Equatable {
    var viewMode: String
    var showsKind = true
    var showsSize = true
    var showsModified = true
    var sortFields: [String] = ["Name"]
    var sortAscending: [Bool] = [true]
    var iconSize: Double?
}

@MainActor
final class FolderViewStore: ObservableObject {
    static let shared = FolderViewStore()
    /// Cambia cuando cambia el tamaño de iconos de alguna ventana (para redibujar).
    @Published private(set) var version = 0

    final class State {
        var iconSize: Double?
        var autoURL: URL?
        var autoRule: FolderViewRule?
    }
    private let states = NSMapTable<BrowserModel, State>.weakToStrongObjects()

    func state(_ browser: BrowserModel) -> State {
        if let s = states.object(forKey: browser) { return s }
        let s = State()
        states.setObject(s, forKey: browser)
        return s
    }

    fileprivate func bump() { version &+= 1 }
}

@MainActor
enum WindowsFolderViews {
    static let key = "windows.folderViews"
    static let ruleKeyPrefix = "folderViewRule."
    static let templateKeyPrefix = "folderTemplate."
    static let iconSizeKeyPrefix = "folderIconSize."
    static let prefKeyPrefix = "folderViewPreference."

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    // MARK: Tipo de carpeta

    /// Tipo por la ruta (carpetas conocidas) o por lo que contiene (mayoría de fotos, vídeos, música…).
    nonisolated static func kind(of folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                 sample: (URL) -> [String] = WindowsFolderViews.sampleExtensions) -> FolderKind {
        let path = folder.standardizedFileURL.path
        let known: [(String, FolderKind)] = [("Pictures", .pictures), ("Movies", .videos), ("Music", .music), ("Documents", .documents)]
        for (name, kind) in known where path == home.appendingPathComponent(name).path { return kind }
        if appFolders(home: home).contains(path) { return .applications }
        return kind(forExtensions: sample(folder))
    }

    /// Carpetas de aplicaciones: siempre en iconos, como el Launchpad / el Finder.
    nonisolated static func appFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
         home.appendingPathComponent("Applications").path]
    }

    nonisolated static let appsMigratedKey = "folderViews.appsAsIcons"
    /// Una vez (app instalada): olvida la vista en lista guardada antes en las carpetas de aplicaciones,
    /// que ganaba a la plantilla nueva.
    nonisolated static func migrateAppFolders(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: appsMigratedKey) else { return }
        for path in appFolders() { defaults.removeObject(forKey: "folderViewPreference.\(path)") }
        defaults.set(true, forKey: appsMigratedKey)
    }

    nonisolated static func kind(forExtensions extensions: [String]) -> FolderKind {
        if extensions.count >= 3, Double(extensions.filter { $0 == "app" }.count) / Double(extensions.count) >= 0.5 { return .applications }
        let types = extensions.compactMap { UTType(filenameExtension: $0) }
        guard types.count >= 3 else { return .general }
        func share(_ parent: UTType) -> Double { Double(types.filter { $0.conforms(to: parent) }.count) / Double(types.count) }
        if share(.image) >= 0.5 { return .pictures }
        if share(.movie) >= 0.5 { return .videos }
        if share(.audio) >= 0.5 { return .music }
        let documentTypes: [UTType] = [.pdf, .text, .presentation, .spreadsheet, .rtf, UTType("org.openxmlformats.wordprocessingml.document") ?? .data, UTType("com.microsoft.word.doc") ?? .data]
        let docs = types.filter { t in documentTypes.contains { t.conforms(to: $0) } }.count
        if Double(docs) / Double(types.count) >= 0.5 { return .documents }
        return .general
    }

    /// Extensiones de hasta 300 elementos (sin leer metadatos: rápido también en carpetas enormes).
    nonisolated static func sampleExtensions(_ folder: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]) else { return [] }
        var result: [String] = []
        while let url = enumerator.nextObject() as? URL, result.count < 300 {
            let ext = url.pathExtension
            if !ext.isEmpty { result.append(ext.lowercased()) }
        }
        return result
    }

    // MARK: Reglas y plantillas

    static func rule(forKey key: String, _ defaults: UserDefaults = .standard) -> FolderViewRule? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FolderViewRule.self, from: $0) }
    }

    static func store(_ rule: FolderViewRule?, key: String, _ defaults: UserDefaults = .standard) {
        if let rule, let data = try? JSONEncoder().encode(rule) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// La regla de la carpeta superior más cercana con «Aplicar a las subcarpetas» (también la propia).
    static func inheritedRule(for folder: URL, _ defaults: UserDefaults = .standard) -> (URL, FolderViewRule)? {
        // Por texto: la carpeta superior de «/» en URL es «/..» y el bucle no terminaba.
        var path = folder.standardizedFileURL.path
        while true {
            if let rule = rule(forKey: ruleKeyPrefix + path, defaults) { return (URL(fileURLWithPath: path), rule) }
            if path == "/" || path.isEmpty { return nil }
            let parent = (path as NSString).deletingLastPathComponent
            path = parent.isEmpty ? "/" : parent
        }
    }

    static func template(for kind: FolderKind, _ defaults: UserDefaults = .standard) -> FolderViewRule {
        if let saved = rule(forKey: templateKeyPrefix + kind.rawValue, defaults) { return saved }
        let factory = kind.factoryView
        // «Elementos generales» sigue la vista por defecto de Ajustes → Inicio.
        let mode = kind == .general ? BehaviorSettings.defaultViewMode : factory.mode
        return FolderViewRule(viewMode: mode.rawValue, iconSize: factory.iconSize)
    }

    /// Lo que se ve en una carpeta sin vista propia.
    static func defaultRule(for folder: URL, _ defaults: UserDefaults = .standard) -> FolderViewRule {
        if let (_, rule) = inheritedRule(for: folder, defaults) { return rule }
        return template(for: kind(of: folder), defaults)
    }

    // MARK: Enganches en BrowserModel

    /// `restoreViewPreferences`: la carpeta no tiene vista propia. `true` = aplicada la de Windows.
    @discardableResult
    static func applyDefault(for url: URL, in browser: BrowserModel) -> Bool {
        guard isOn(), !HomePage.isHome(url) else { return false }
        let rule = defaultRule(for: url)
        apply(rule, to: browser)
        let state = FolderViewStore.shared.state(browser)
        state.autoURL = url.standardizedFileURL
        state.autoRule = current(browser, iconSize: rule.iconSize)
        return true
    }

    /// `restoreViewPreferences`: tamaño de iconos propio de la carpeta (o el de su regla/plantilla).
    static func restoreIconSize(for url: URL, in browser: BrowserModel) {
        guard isOn() else { return }
        let state = FolderViewStore.shared.state(browser)
        let saved = UserDefaults.standard.object(forKey: iconSizeKeyPrefix + url.standardizedFileURL.path) as? Double
        let hasOwnView = UserDefaults.standard.data(forKey: prefKeyPrefix + url.standardizedFileURL.path) != nil
        let next = saved ?? (HomePage.isHome(url) || hasOwnView ? nil : defaultRule(for: url).iconSize)
        if state.iconSize != next { state.iconSize = next; FolderViewStore.shared.bump() }
        state.autoURL = nil
        state.autoRule = nil
    }

    /// `saveViewPreferences`: no guardar como propia la vista puesta por una regla o plantilla
    /// (si el usuario no la ha cambiado). `true` = no guardar.
    static func skipsSave(for browser: BrowserModel) -> Bool {
        guard isOn() else { return false }
        let state = FolderViewStore.shared.state(browser)
        if let auto = state.autoRule, state.autoURL == browser.currentURL.standardizedFileURL,
           current(browser, iconSize: auto.iconSize) == auto { return true }
        // Se guarda como vista propia: con ella, el tamaño de iconos que se está viendo.
        if let size = state.iconSize, let folder = HomePage.folderOnly(browser.currentURL) {
            UserDefaults.standard.set(size, forKey: iconSizeKeyPrefix + folder.standardizedFileURL.path)
        }
        state.autoRule = nil
        return false
    }

    static func iconSize(for browser: BrowserModel) -> Double? {
        guard isOn() else { return nil }
        return FolderViewStore.shared.state(browser).iconSize
    }

    /// Cambiar el tamaño de iconos: en la carpeta (Windows) o el general (original).
    static func setIconSize(_ size: Double, for browser: BrowserModel) {
        let size = min(128, max(32, size))
        guard isOn(), let folder = HomePage.folderOnly(browser.currentURL) else {
            UserDefaults.standard.set(size, forKey: BehaviorSettings.iconSizeKey)
            return
        }
        let state = FolderViewStore.shared.state(browser)
        state.iconSize = size
        state.autoRule = nil
        UserDefaults.standard.set(size, forKey: iconSizeKeyPrefix + folder.standardizedFileURL.path)
        browser.saveViewPreferences() // a partir de ahora, vista propia
        FolderViewStore.shared.bump()
    }

    static func effectiveIconSize(for browser: BrowserModel) -> Double {
        iconSize(for: browser) ?? (UserDefaults.standard.object(forKey: BehaviorSettings.iconSizeKey) as? Double ?? BehaviorSettings.defaultIconSize)
    }

    static func current(_ browser: BrowserModel, iconSize: Double?) -> FolderViewRule {
        FolderViewRule(viewMode: browser.viewMode.rawValue, showsKind: browser.showsKindColumn, showsSize: browser.showsSizeColumn,
                       showsModified: browser.showsModifiedColumn, sortFields: browser.sortCriteria.map(\.field.rawValue),
                       sortAscending: browser.sortCriteria.map(\.ascending), iconSize: iconSize)
    }

    static func apply(_ rule: FolderViewRule, to browser: BrowserModel) {
        browser.viewMode = FileViewMode(rawValue: rule.viewMode) ?? .list
        browser.showsKindColumn = rule.showsKind
        browser.showsSizeColumn = rule.showsSize
        browser.showsModifiedColumn = rule.showsModified
        let sort = zip(rule.sortFields, rule.sortAscending).compactMap { field, ascending in
            SortField(rawValue: field).map { SortCriterion(field: $0, ascending: ascending) }
        }
        if !sort.isEmpty, sort.map(\.field) != browser.sortCriteria.map(\.field) || sort.map(\.ascending) != browser.sortCriteria.map(\.ascending) {
            browser.sortCriteria = sort
            browser.sortedAgain()
        }
        let state = FolderViewStore.shared.state(browser)
        if state.iconSize != rule.iconSize { state.iconSize = rule.iconSize; FolderViewStore.shared.bump() }
    }

    // MARK: Acciones del menú «Ver → Opciones de carpeta»

    /// «Aplicar esta vista a las subcarpetas»: las subcarpetas sin cambios propios la siguen.
    static func applyToSubfolders(from browser: BrowserModel) {
        guard let folder = HomePage.folderOnly(browser.currentURL)?.standardizedFileURL else { return }
        store(current(browser, iconSize: iconSize(for: browser)), key: ruleKeyPrefix + folder.path)
        removeSaved(where: { $0.hasPrefix(folder.path + "/") })
        browser.saveViewPreferences()
    }

    /// «Aplicar a todas las carpetas de este tipo» (Windows: Opciones de carpeta → Aplicar a las carpetas).
    static func applyToAllOfKind(from browser: BrowserModel) {
        guard let folder = HomePage.folderOnly(browser.currentURL)?.standardizedFileURL else { return }
        let kind = kind(of: folder)
        store(current(browser, iconSize: iconSize(for: browser)), key: templateKeyPrefix + kind.rawValue)
        let paths = savedFolderPaths().filter { $0 != folder.path }
        Task.detached(priority: .utility) {
            let same = paths.filter { WindowsFolderViews.kind(of: URL(fileURLWithPath: $0)) == kind }
            await MainActor.run { WindowsFolderViews.removeSaved(where: { same.contains($0) }) }
        }
    }

    static func resetFolder(_ browser: BrowserModel) {
        guard let folder = HomePage.folderOnly(browser.currentURL)?.standardizedFileURL else { return }
        removeSaved(where: { $0 == folder.path })
        store(nil, key: ruleKeyPrefix + folder.path)
        applyDefault(for: folder, in: browser)
    }

    /// «Restablecer carpetas»: todas vuelven a la vista de su tipo.
    static func resetAll(_ browser: BrowserModel?) {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys
        where [prefKeyPrefix, ruleKeyPrefix, templateKeyPrefix, iconSizeKeyPrefix].contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
        if let browser, let folder = HomePage.folderOnly(browser.currentURL) { applyDefault(for: folder, in: browser) }
    }

    static func savedFolderPaths() -> [String] {
        UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefKeyPrefix) }
            .map { String($0.dropFirst(prefKeyPrefix.count)) }
    }

    static func removeSaved(where matches: (String) -> Bool) {
        let defaults = UserDefaults.standard
        for path in savedFolderPaths() where matches(path) {
            defaults.removeObject(forKey: prefKeyPrefix + path)
            defaults.removeObject(forKey: iconSizeKeyPrefix + path)
        }
    }

    static func hasOwnView(_ browser: BrowserModel) -> Bool {
        UserDefaults.standard.data(forKey: prefKeyPrefix + browser.currentURL.standardizedFileURL.path) != nil
    }
}

// MARK: - Ajustes

struct WindowsFolderViewsSection: View {
    @AppStorage(WindowsFolderViews.key) private var on = false
    @State private var templates: [FolderKind: FolderViewRule] = [:]
    @State private var confirmingReset = false

    var body: some View {
        Section {
            Toggle(isOn: $on) {
                Label("Folder views like Windows", systemImage: "rectangle.3.group")
                Text("Each folder keeps its own view, sort and icon size. A folder you haven’t changed takes the view of a parent folder where you chose “Apply to subfolders”, or else the view of its type: pictures and videos in big icons, documents and music in a list, like Windows. Change them from the “View” button in the toolbar. Off: a folder without its own view keeps the view you had, as before.")
            }
            SettingsPreviewBox(title: "Preview: opening folders you never changed") {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(FolderKind.allCases) { kind in
                        let rule = on ? (templates[kind] ?? WindowsFolderViews.template(for: kind)) : nil
                        VStack(spacing: 4) {
                            Image(systemName: kind.symbol).font(.system(size: 20)).foregroundStyle(.blue)
                            Text(kind.title).font(.caption2)
                            Image(systemName: rule.map { symbol(FileViewMode(rawValue: $0.viewMode) ?? .list) } ?? "arrow.uturn.backward")
                                .foregroundStyle(.secondary)
                            Text(rule.map { LocalizedStringKey(FileViewMode(rawValue: $0.viewMode)?.rawValue ?? "List") } ?? "Previous view")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(minWidth: 64)
                    }
                }
            }
            ForEach(FolderKind.allCases) { kind in
                Picker(selection: binding(kind)) {
                    ForEach(FileViewMode.allCases) { mode in Text(LocalizedStringKey(mode.rawValue)).tag(mode.rawValue) }
                } label: {
                    Label(kind.title, systemImage: kind.symbol)
                }
                .disabled(!on)
            }
            if !on { DisabledReason("Turn on “Folder views like Windows” to choose the view of each folder type.") }
            Button("Reset Folders…") { confirmingReset = true }
                .disabled(!on)
                .confirmationDialog("Reset all folders to the view of their type?", isPresented: $confirmingReset) {
                    Button("Reset Folders", role: .destructive) { WindowsFolderViews.resetAll(KeyWindowFocus.shared.browser); templates = [:] }
                } message: {
                    Text("Every folder forgets the view, sort and icon size you gave it, and “Apply to subfolders” is removed.")
                }
        } header: { Text("Folder views") }
        .onAppear { reloadTemplates() }
    }

    private func reloadTemplates() {
        templates = Dictionary(uniqueKeysWithValues: FolderKind.allCases.map { ($0, WindowsFolderViews.template(for: $0)) })
    }

    private func binding(_ kind: FolderKind) -> Binding<String> {
        Binding(get: { (templates[kind] ?? WindowsFolderViews.template(for: kind)).viewMode },
                set: { mode in
                    var rule = templates[kind] ?? WindowsFolderViews.template(for: kind)
                    rule.viewMode = mode
                    WindowsFolderViews.store(rule, key: WindowsFolderViews.templateKeyPrefix + kind.rawValue)
                    templates[kind] = rule
                })
    }

    private func symbol(_ mode: FileViewMode) -> String {
        switch mode {
        case .list: "list.bullet"
        case .compact: "square.grid.3x1.below.line.grid.1x2"
        case .icons: "square.grid.2x2"
        }
    }
}
