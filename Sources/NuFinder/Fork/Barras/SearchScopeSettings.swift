import SwiftUI

/// Fork: el usuario casi nunca busca en subcarpetas. Con `search.folderOnly` la búsqueda empieza en la
/// carpeta abierta y se activa desde «Visualización» o «Ver»; `search.showsScopeMenu` quita el
/// desplegable de la barra de búsqueda. Sin tocar nada: como el original (subcarpetas y desplegable).
enum SearchScopeSettings {
    static let folderOnlyKey = "search.folderOnly"
    static let showsMenuKey = "search.showsScopeMenu"

    static func initialScope(_ defaults: UserDefaults = .standard) -> SearchScope {
        defaults.bool(forKey: folderOnlyKey) ? .folder : .subfolders
    }

    @MainActor
    static func apply(_ scope: SearchScope, to browser: BrowserModel) {
        browser.searchScope = scope
        browser.searchSubfolders = scope != .folder
        if scope == .folder { browser.searchContents = false }
        browser.updateSearch()
    }
}

/// «Buscar en subcarpetas», con marca cuando está activo.
struct SearchSubfoldersMenuItem: View {
    let browser: () -> BrowserModel
    @AppStorage(SearchScopeSettings.folderOnlyKey) private var folderOnly = false

    var body: some View {
        Toggle("Search in subfolders", isOn: Binding(get: { !folderOnly }, set: { on in
            folderOnly = !on
            SearchScopeSettings.apply(on ? .subfolders : .folder, to: browser())
        }))
    }
}

struct SearchScopeSection: View {
    @AppStorage(SearchScopeSettings.folderOnlyKey) private var folderOnly = false
    @AppStorage(SearchScopeSettings.showsMenuKey) private var showsMenu = true

    var body: some View {
        Section("Search") {
            HStack {
                Image(systemName: "magnifyingglass")
                Text("Search by file name")
                Spacer()
                if showsMenu { Label(folderOnly ? "This Folder" : "Subfolders", systemImage: folderOnly ? "folder" : "folder.badge.gearshape") }
                Image(systemName: "slider.horizontal.3")
            }
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Toggle(isOn: $folderOnly) {
                Label("Search only in the open folder", systemImage: "folder")
                Text("Subfolders are searched when you turn on “Search in subfolders” in the View menu.")
            }
            Toggle(isOn: $showsMenu) {
                Label("Show the scope menu in the search bar", systemImage: "chevron.down")
            }
        }
    }
}
