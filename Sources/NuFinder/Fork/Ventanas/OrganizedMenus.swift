import AppKit
import SwiftUI

/// Fork: menús Archivo y Visualización ordenados por grupos, solo con lo de uso diario
/// (el usuario: «opciones basura que nunca usaré»). Lo de configurar una vez (pestañas en la barra
/// de arriba, barra de pestañas, ruta, tema) sigue en Ajustes. Sin «Mostrar en Finder», «Cerrar»,
/// «Cerrar todo» ni «Reabrir ventana cerrada». `menu.organized` apagado = menús de antes.
enum OrganizedMenus {
    static let key = "menu.organized"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    /// Títulos de cada grupo, en orden (para pruebas y para que no se cuele nada quitado).
    static let fileItems = ["New Window", "New Tab", "New Folder", "New File", "|",
                            "Go to Folder…", "Connect to Server…", "Open in Terminal", "Quick Look", "|",
                            "Batch Rename", "Duplicate", "Copy Path", "Get Info", "Calculate Size",
                            "Compress to ZIP", "Extract Here", "Send with AirDrop", "|",
                            "Move to Trash", "Empty Trash…", "|",
                            "Close Tab", "Reopen Closed Tab"]
    static let removedFromFile = ["Reveal in Finder", "Close", "Close All", "Reopen Closed Window"]
}

struct OrganizedMenuCommands: Commands {
    let browser: () -> BrowserModel
    let operations: () -> FileOperationManager
    let terminalKey: String
    @AppStorage(OrganizedMenus.key) private var on = false
    @ObservedObject private var previewPanes = WindowPreview.shared
    @AppStorage(ListColumnSettings.showsCreatedKey) private var showsCreated = false
    @AppStorage(AddedDate.columnKey) private var showsAdded = false
    @AppStorage(LayoutSettings.showsSearchKey) private var showsSearch = true
    @AppStorage(StatusBarSettings.visibleKey) private var statusBar = true
    @ObservedObject private var splitPanes = WindowSplitPanes.shared
    @ObservedObject private var keyFocus = KeyWindowFocus.shared

    private var hasSelection: Bool { !browser().selection.isEmpty }

    private func bind(_ path: ReferenceWritableKeyPath<BrowserModel, Bool>) -> Binding<Bool> {
        Binding(get: { browser()[keyPath: path] }, set: { browser()[keyPath: path] = $0 })
    }

    var body: some Commands {
        if on { CommandGroup(replacing: .saveItem) {} } // sin «Cerrar» ni «Cerrar todo» del sistema
        if on { CommandGroup(replacing: .newItem) { fileMenu } } // sustituye también la «Nueva ventana» del sistema
        CommandGroup(after: .toolbar) {
            if on { viewMenu }
        }
    }

    @ViewBuilder private var fileMenu: some View {
        Group {
            Button("New Window") { WindowService.open(at: HomePage.newWindowURL(from: browser().currentURL)) }.keyboardShortcut("n")
            Button("New Tab") { browser().newTab() }.keyboardShortcut("t")
            Button("New Folder") { browser().showsNewFolderPrompt = true }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New File") { browser().requestNewFile() }.keyboardShortcut("n", modifiers: [.command, .option])
        }
        Divider()
        Group {
            Button("Go to Folder…") { browser().requestAddressFocus() }.keyboardShortcut("g", modifiers: [.command, .shift])
            Button("Connect to Server…") { browser().requestConnectToServer() }.keyboardShortcut("k")
            Button("Open in Terminal") { TerminalService.open(at: HomePage.realFolder(browser().currentURL)) }
                .keyboardShortcut(KeyEquivalent(terminalKey.first ?? "t"), modifiers: [.command, .option])
            Button("Quick Look") { QuickLookService.shared.show(Array(browser().selection)) }
                .keyboardShortcut(.space, modifiers: []).disabled(!hasSelection)
        }
        Divider()
        Group {
            Button("Batch Rename") { browser().showsBatchRenamePrompt = true }.disabled(!hasSelection)
            Button("Duplicate") { let b = browser(), o = operations(); Task { await b.duplicateSelection(using: o) } }
                .keyboardShortcut("d").disabled(!hasSelection)
            Button("Copy Path") { FileActionService.copyPaths(Array(browser().selection)) }
                .keyboardShortcut("c", modifiers: [.command, .option]).disabled(!hasSelection)
            Button("Get Info") { browser().showInfoForSelection() }.keyboardShortcut("i").disabled(!hasSelection)
            Button("Calculate Size") { browser().calculateSelectedSizes() }.disabled(!hasSelection)
            Button("Compress to ZIP") { browser().createArchiveFromSelection() }.disabled(!hasSelection)
            Button("Extract Here") { browser().extractSelectedArchives() }
                .disabled(!browser().selection.contains(where: ArchiveService.isArchive))
            Button("Send with AirDrop") { AirDropPage.send(Array(browser().selection)) }.disabled(!hasSelection)
        }
        Divider()
        Group {
            Button("Move to Trash") { browser().moveSelectionToTrash() }
                .keyboardShortcut(.delete, modifiers: .command).disabled(!hasSelection)
            Button("Empty Trash…") { SidebarExtras.emptyTrash(model: browser()) }
        }
        Divider()
        Group {
            Button("Close Tab") {
                let b = browser()
                if b.tabs.count > 1 { b.closeTab(b.activeTabID) } else { NSApp.keyWindow?.close() }
            }
            .keyboardShortcut("w")
            Button("Reopen Closed Tab") { browser().reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(!browser().canReopenClosedTab)
        }
    }

    @ViewBuilder private var viewMenu: some View {
        Group {
            Button("As List") { browser().viewMode = .list }.keyboardShortcut("1")
            Button("As Compact") { browser().viewMode = .compact }.keyboardShortcut("2")
            Button("As Icons") { browser().viewMode = .icons }.keyboardShortcut("3")
            Button("Bigger Icons") { WindowsFolderViews.setIconSize(WindowsFolderViews.effectiveIconSize(for: browser()) + 8, for: browser()) }.keyboardShortcut("+")
            Button("Smaller Icons") { WindowsFolderViews.setIconSize(WindowsFolderViews.effectiveIconSize(for: browser()) - 8, for: browser()) }.keyboardShortcut("-")
            Menu("Sort By") {
                ForEach(SortField.allCases) { field in
                    Button(LocalizedStringKey(field.rawValue)) {
                        let model = browser()
                        let ascending = model.sortCriteria.first?.field == field ? !(model.sortCriteria.first?.ascending ?? true) : true
                        model.sortCriteria = [SortCriterion(field: field, ascending: AddedDate.ascending(ascending, choosing: field, from: model.sortCriteria.first?.field))]
                        model.sortedAgain()
                    }
                }
            }
            Menu("Columns") {
                Toggle("Kind", isOn: bind(\.showsKindColumn))
                Toggle("Size", isOn: bind(\.showsSizeColumn))
                Toggle("Date Modified", isOn: bind(\.showsModifiedColumn))
                Toggle("Date Created", isOn: $showsCreated)
                Toggle("Date Added", isOn: $showsAdded)
            }
        }
        Divider()
        Group {
            Toggle("Folder Tree in Sidebar", isOn: bind(\.showsTree))
            Toggle("Preview Pane", isOn: previewPanes.keyWindowBinding).keyboardShortcut("p", modifiers: [.command, .option])
            Toggle("Split Pane", isOn: splitPanes.keyWindowBinding).keyboardShortcut("s", modifiers: [.command, .option])
            Toggle("Status Bar", isOn: $statusBar)
            Toggle("Search bar", isOn: SearchButton.isOn
                ? Binding(get: { SearchButton.isOpen(in: browser()) }, set: { SearchButton.setOpen($0, in: browser()) }) : $showsSearch)
            SearchSubfoldersMenuItem(browser: browser)
            Button { browser().toggleHiddenFiles() } label: {
                Text(browser().showsHiddenFiles ? String(localized: "Hide Hidden Files") : String(localized: "Show Hidden Files"))
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Reload") { browser().reload() }.keyboardShortcut("r")
        }
        Divider()
        Group {
            Button("Back") { browser().goBack() }.keyboardShortcut("[")
            Button("Forward") { browser().goForward() }.keyboardShortcut("]")
            Button("Enclosing Folder") { browser().goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
            Menu("Recent Locations") {
                ForEach(browser().recentLocations, id: \.self) { url in
                    Button(url.path) { browser().navigate(to: url) }
                }
            }
        }
    }
}

struct OrganizedMenusToggle: View {
    @AppStorage(OrganizedMenus.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Tidy File and View menus", systemImage: "list.bullet.indent")
            Text("File: New · Open · Selection · Trash · Close tab. View: View · Show · Go. Only what you use every day; settings you change once stay in Settings. Off: the menus as before.")
        }
        HStack(alignment: .top, spacing: 18) {
            column("File", ["New Folder", "Quick Look", "Batch Rename", "Move to Trash"])
            column("View", ["As Icons", "Preview Pane", "Back"])
        }
        .opacity(on ? 1 : 0.4)
        .accessibilityHidden(true)
    }

    private func column(_ title: LocalizedStringKey, _ items: [LocalizedStringKey]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.bold())
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Text(item).font(.caption).foregroundStyle(.secondary)
                Divider()
            }
        }
        .frame(width: 140, alignment: .leading)
    }
}
