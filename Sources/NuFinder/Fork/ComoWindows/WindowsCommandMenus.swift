import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WindowsCommandMenus: View {
    @ObservedObject var browser: BrowserModel
    @AppStorage("toolbar.windowsMenus") private var shows = false
    @AppStorage("toolbar.windowsViewButton") private var showsViewButton = true
    @AppStorage(WindowsFilter.key) private var filtersOn = false
    @ObservedObject private var store = FolderViewStore.shared
    @ObservedObject private var previewPanes = WindowPreview.shared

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
                Button { previewPanes.set(!previewPanes.isOn(browser), for: browser) } label: { check(previewPanes.isOn(browser), "Preview pane") }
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
        browser.sortCriteria = [SortCriterion(field: field, ascending: AddedDate.ascending(ascending, choosing: field, from: browser.sortCriteria.first?.field))]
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
        browser.sortCriteria = [SortCriterion(field: field, ascending: AddedDate.ascending(ascending, choosing: field, from: browser.sortCriteria.first?.field))]
        browser.sortedAgain()
    }
}
