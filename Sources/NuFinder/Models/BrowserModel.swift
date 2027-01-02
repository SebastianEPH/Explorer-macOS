import AppKit
import Foundation
import NetFS
import SwiftUI

struct FavoriteLocation: Identifiable {
    let url: URL
    let title: String
    let icon: String
    let isBuiltIn: Bool

    var id: URL { url }
}

struct BrowserTab: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var history: [URL]
    var historyIndex: Int
    var isPinned = false

    var title: String {
        if HomePage.isHome(url) { return HomePage.title(for: url) } // Fork
        return FolderDisplayName.name(for: url) // Fork: «Papelera» en vez de «.Trash»
    }
}

struct FolderViewPreference: Codable {
    var viewMode: String
    var showsKind: Bool
    var showsSize: Bool
    var showsModified: Bool
    var sortFields: [String]
    var sortAscending: [Bool]
}

@MainActor
final class BrowserModel: ObservableObject {
    @Published var currentURL: URL
    @Published var items: [FileItem] = []
    @Published var selection: Set<URL> = []
    @Published private(set) var isMarqueeSelecting = false
    @Published private(set) var marqueePreviewURL: URL?
    @Published var addressText = ""
    @Published var errorMessage: String?
    @Published var showsTree = false
    @Published var showsNewFilePrompt = false { didSet { if showsNewFilePrompt, WindowsNewItem.createInline(folder: false, in: self) { showsNewFilePrompt = false } } } // Fork: como Windows
    @Published var showsNewFolderPrompt = false { didSet { if showsNewFolderPrompt, WindowsNewItem.createInline(folder: true, in: self) { showsNewFolderPrompt = false } } } // Fork: como Windows
    @Published var showsConnectToServer = false
    @Published var serverAddress = "smb://"
    @Published private(set) var isConnectingToServer = false
    @Published private(set) var recentServers: [String] = []
    @Published var showsHiddenFiles = BehaviorSettings.showsHiddenByDefault // Fork
    @Published var itemForInfo: FileItem?
    @Published var renameTarget: URL?
    @Published var sortCriteria = [SortCriterion(field: .name, ascending: true)]
    @Published private(set) var cutItems: Set<URL> = []
    @Published private(set) var customFavorites: [URL] = []
    @Published private(set) var favoriteOrderPaths: [String] = []
    @Published private(set) var tabs: [BrowserTab] = []
    @Published var activeTabID: UUID
    @Published private(set) var recentLocations: [URL] = []
    @Published var addressFocusToken = UUID()
    @Published var searchFocusToken = UUID()
    @Published var searchOpenTabs: Set<UUID> = [] // Fork: pestañas con la búsqueda abierta con la lupa
    @Published var addressBlurToken = UUID()
    @Published private(set) var isEditingAddress = false
    @Published private(set) var isLoading = false
    @Published var searchText = ""
    @Published var searchSubfolders = SearchScopeSettings.initialScope() != .folder // Fork
    @Published var searchScope: SearchScope = SearchScopeSettings.initialScope() // Fork
    @Published var searchContents = false
    @Published var searchMatchMode: SearchMatchMode = .contains
    @Published var searchKindFilter: SearchKindFilter = .all
    @Published var minimumSearchSizeMB = 0
    @Published var modifiedWithinDays = 0
    @Published var usesSpotlight = true
    @Published private(set) var searchResults: [FileItem] = []
    @Published private(set) var isSearching = false
    @Published private(set) var savedSearches: [String] = []
    @Published var viewMode: FileViewMode = BehaviorSettings.defaultViewMode // Fork
    @Published var showsKindColumn = true
    @Published var showsSizeColumn = true
    @Published var showsModifiedColumn = true
    @Published var showsBatchRenamePrompt = false
    @Published var showsTagPrompt = false
    @Published var showsCommandPalette = false
    @Published var tagText = ""
    @Published var detailTitle: String?
    @Published var detailText = ""
    @Published var archiveJobs: [ArchiveJob] = [] // Fork: descomprimir y comprimir en marcha

    private var history: [URL] = []
    private var historyIndex = -1
    private var clipboard: [URL] { // Fork: compartido entre ventanas
        get { WindowsClipboard.external() ?? SharedClipboard.urls } set { SharedClipboard.urls = newValue; WindowsClipboard.publish(newValue, cut: SharedClipboard.isCut) } // Fork: y con otras apps
    }
    private var clipboardIsCut: Bool {
        get { WindowsClipboard.external() == nil && SharedClipboard.isCut } set { SharedClipboard.isCut = newValue; WindowsClipboard.publish(SharedClipboard.urls, cut: newValue) } // Fork
    }
    private let watcher = DirectoryWatcher()
    let tabMemory = TabMemory() // Fork
    @Published var diskForInfo: DiskInfoTarget? // Fork: «Información del disco…»
    @Published var missingFolders: Set<String> = [] // Fork: pestañas cuya carpeta ya no existe (`MissingFolders`)
    private var undoActions: [() -> Void] = []
    private let persistsSession: Bool
    private let defaults: UserDefaults
    private var closedTabs: [BrowserTab] = []
    private var reloadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var selectionAnchor: URL?
    private let spotlight = SpotlightSearchService()
    private var favoriteViewPreferences: [String: FolderViewPreference] = [:]
    private var favoritesSettingsObserver: NSObjectProtocol? // Fork: Ajustes → Favoritos
    private var clipboardObserver: NSObjectProtocol? // Fork: portapapeles compartido

    var canUndo: Bool { !undoActions.isEmpty }
    var canReopenClosedTab: Bool { !closedTabs.isEmpty }

    init(initialURL: URL? = nil, restoresSession: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        persistsSession = restoresSession
        let home = BehaviorSettings.startURL(defaults) ?? FileManager.default.homeDirectoryForCurrentUser // Fork
        let restored = restoresSession && BehaviorSettings.restoresTabs(defaults) ? defaults.stringArray(forKey: "openTabPaths")?
            .filter(Self.isRestorableSessionPath)
            .map(Self.storedDirectoryURL) ?? [] : []
        let initialURLs = initialURL.map { [$0] } ?? (restored.isEmpty ? [home] : restored)
        let pinnedPaths = Set(defaults.stringArray(forKey: "pinnedTabPaths") ?? [])
        let initialTabs = initialURLs.map {
            BrowserTab(
                id: UUID(),
                url: $0,
                history: [$0],
                historyIndex: 0,
                isPinned: pinnedPaths.contains($0.path)
            )
        }
        let restoredActiveIndex = restoresSession
            ? min(defaults.integer(forKey: "activeTabIndex"), initialTabs.count - 1)
            : 0
        tabs = initialTabs
        activeTabID = initialTabs[restoredActiveIndex].id
        currentURL = initialTabs[restoredActiveIndex].url
        history = initialTabs[restoredActiveIndex].history
        historyIndex = initialTabs[restoredActiveIndex].historyIndex
        recentLocations = defaults.stringArray(forKey: "recentLocationPaths")?
            .map(Self.storedDirectoryURL) ?? []
        savedSearches = defaults.stringArray(forKey: "savedSearches") ?? []
        recentServers = defaults.stringArray(forKey: "recentSMBServers") ?? []
        customFavorites = defaults.stringArray(forKey: "customFavoritePaths")?
            .map(Self.storedDirectoryURL) ?? []
        favoriteOrderPaths = defaults.stringArray(forKey: "favoriteOrderPaths") ?? []
        if let data = defaults.data(forKey: "favoriteViewPreferences"),
           let decoded = try? JSONDecoder().decode([String: FolderViewPreference].self, from: data) {
            favoriteViewPreferences = decoded
        }
        favoritesSettingsObserver = NotificationCenter.default.addObserver(
            forName: FavoritesSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reloadFavoritesFromSettings() } }
        clipboardObserver = NotificationCenter.default.addObserver(
            forName: SharedClipboard.didChange, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.objectWillChange.send() } }
        navigate(to: currentURL, addingHistory: false)
    }

    static func storedDirectoryURL(_ path: String) -> URL {
        // Supplying the directory hint prevents URL initialization from
        // calling lstat. A stale network mount can otherwise block app launch
        // before SwiftUI has created its first window.
        URL(filePath: path, directoryHint: .isDirectory)
    }

    static func isRestorableSessionPath(_ path: String) -> Bool {
        let standardized = NSString(string: path).standardizingPath
        // Mounted volumes are transient. Keep their server addresses in the
        // recent-server list, but begin a fresh local tab after a relaunch.
        return standardized != "/Volumes" && !standardized.hasPrefix("/Volumes/")
    }

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }
    var canPaste: Bool { !clipboard.isEmpty }

    func navigate(to rawURL: URL, addingHistory: Bool = true) {
        if DiskOpening.hold(rawURL, in: self, addingHistory: addingHistory) { return } // Fork: disco dormido, sin congelar
        // Foundation can identify a symlink-to-folder but still reject
        // contentsOfDirectory(at:) when handed the link URL. Browse the
        // canonical target so loading, watching, breadcrumbs, and Go Up all
        // operate on the real directory.
        let url = HomePage.isHome(rawURL) ? (AirDropPage.isPage(rawURL) ? AirDropPage.url : NetworkPage.isPage(rawURL) ? NetworkPage.url : HomePage.url) : rawURL.resolvingSymlinksInPath().standardizedFileURL // Fork: «Este Mac»
        var isDirectory: ObjCBool = false
        let staysHere = !addingHistory && (MissingFolders.style(defaults) == .message || MissingFolders.style(defaults) == .close && rawURL == currentURL) // Fork: pestaña restaurada o atrás/adelante a una carpeta borrada: lo explica la pestaña
        guard staysHere || HomePage.isHome(url) || FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && // Fork
              isDirectory.boolValue else {
            errorMessage = String(localized: "The folder “\(url.path)” could not be opened.")
            if !addingHistory, let tab = tabs.first(where: { $0.id == activeTabID }) { historyIndex = tab.historyIndex } // Fork: atrás/adelante a una carpeta borrada: se sigue donde se estaba
            return
        }
        if url != currentURL { rememberViewBeforeLeaving() } // Fork: la carpeta que se deja conserva la vista que tenía
        leaveSearch() // Fork: al abrir una carpeta se ve la carpeta, no los resultados de antes
        let leaving = currentURL // Fork: WindowsSelection
        currentURL = url
        restoreViewPreferences(for: url)
        addressText = HomePage.folderOnly(url)?.path ?? "" // Fork
        selection.removeAll()
        WindowsSelection.afterNavigating(from: leaving, to: url, in: self) // Fork: al subir, la carpeta de la que se viene queda seleccionada
        if addingHistory {
            if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
            if history.last != url { history.append(url) }
            historyIndex = history.count - 1
        }
        recordRecent(url)
        syncActiveTab()
        reload()
        watcher.watch(url) { [weak self] in self?.reload() }
    }

    func navigateFromAddress() {
        guard !addressText.isEmpty else { return } // Fork: en «Este Mac» el campo está vacío
        if WindowsAddressBar.handle(addressText, in: self) { return } // Fork: cmd, %USERPROFILE%, rutas relativas…
        let expanded = NSString(string: addressText).expandingTildeInPath
        navigate(to: URL(fileURLWithPath: expanded))
    }

    func requestConnectToServer(_ address: String? = nil) {
        serverAddress = address ?? (recentServers.first ?? "smb://")
        showsConnectToServer = true
    }

    func connectToServer() async {
        guard !isConnectingToServer else { return }
        do {
            let serverURL = try NetworkShareService.smbURL(from: serverAddress)
            isConnectingToServer = true
            defer { isConnectingToServer = false }
            let mountPoints = try await NetworkShareService.mount(serverURL)
            guard let destination = mountPoints.first else {
                throw NetworkShareService.MountError.noMountPoint
            }
            recordRecentServer(serverURL)
            showsConnectToServer = false
            navigate(to: destination)
        } catch is CancellationError {
            // Closing the native authentication or share picker is not an error.
        } catch {
            errorMessage = String(localized: "Couldn’t connect to the server: \(error.localizedDescription)")
        }
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "nufinder",
              url.host == "open",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "path" })?.value else {
            return
        }
        navigate(to: URL(fileURLWithPath: path))
    }

    func beginEditingAddress() {
        // Keep the canonical path visible and editable whenever the field gains focus.
        isEditingAddress = true
        addressText = HomePage.folderOnly(currentURL)?.path ?? "" // Fork
    }

    func endEditingAddress() {
        isEditingAddress = false
    }

    func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        navigate(to: history[historyIndex], addingHistory: false)
    }

    func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        navigate(to: history[historyIndex], addingHistory: false)
    }

    var backHistory: [URL] {
        guard historyIndex > 0 else { return [] }
        return Array(history[..<historyIndex].reversed())
    }

    var forwardHistory: [URL] {
        guard historyIndex < history.count - 1 else { return [] }
        return Array(history[(historyIndex + 1)...])
    }

    func navigateToHistory(_ url: URL) {
        guard let index = history.firstIndex(of: url) else { return }
        historyIndex = index
        navigate(to: url, addingHistory: false)
    }

    func requestAddressFocus() {
        addressFocusToken = UUID()
    }

    func requestAddressBlur() {
        isEditingAddress = false
        addressBlurToken = UUID()
    }

    func newTab(at url: URL? = nil) {
        let destination = (url ?? BehaviorSettings.newTabURL ?? currentURL).resolvingSymlinksInPath().standardizedFileURL // Fork: un enlace abre su carpeta real, como en `navigate`
        let tab = BrowserTab(id: UUID(), url: destination, history: [destination], historyIndex: 0)
        tabs.append(tab)
        persistTabs()
        selectTab(tab.id)
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        guard !tabs[index].isPinned else { return }
        let closed = tabs.remove(at: index)
        tabMemory.forget(closed.id) // Fork
        closedTabs.append(closed)
        if activeTabID == id {
            selectTab(tabs[min(index, tabs.count - 1)].id)
        }
        persistTabs()
    }

    func reopenClosedTab() {
        guard var tab = closedTabs.popLast() else { return }
        tab = BrowserTab(
            id: UUID(),
            url: tab.url,
            history: tab.history,
            historyIndex: tab.historyIndex,
            isPinned: false
        )
        tabs.append(tab)
        selectTab(tab.id)
        persistTabs()
    }

    func duplicateTab(_ id: UUID) {
        guard let source = tabs.first(where: { $0.id == id }) else { return }
        let copy = BrowserTab(
            id: UUID(),
            url: source.url,
            history: source.history,
            historyIndex: source.historyIndex
        )
        tabs.append(copy)
        selectTab(copy.id)
    }

    func togglePinnedTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].isPinned.toggle()
        let tab = tabs.remove(at: index)
        let insertionIndex = tabs.firstIndex(where: { !$0.isPinned }) ?? tabs.endIndex
        if tab.isPinned {
            tabs.insert(tab, at: insertionIndex)
        } else {
            tabs.append(tab)
        }
        persistTabs()
    }

    func selectTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        syncActiveTab()
        if id != activeTabID { rememberViewBeforeLeaving() } // Fork: la carpeta que se deja conserva la vista que tenía
        if id != activeTabID { leaveSearch() } // Fork: la búsqueda era de la otra pestaña
        activeTabID = id
        currentURL = tab.url
        if FolderViewConsistency.isOn(defaults) { restoreViewPreferences(for: tab.url) } // Fork
        history = tab.history
        historyIndex = tab.historyIndex
        addressText = HomePage.folderOnly(tab.url)?.path ?? "" // Fork
        selection.removeAll()
        reload()
        watcher.watch(tab.url) { [weak self] in self?.reload() }
        persistTabs()
    }

    func goUp() {
        if HomePage.isHome(currentURL) { return } // Fork
        if WindowsUp.goUpFromDisk(self) { return } // Fork: desde un disco, a «Este Mac»
        let parent = currentURL.deletingLastPathComponent()
        if parent.path != currentURL.path { navigate(to: parent) }
    }

    func reload() {
        reloadTask?.cancel()
        if HomePage.isHome(currentURL) { items = []; isLoading = false; tabMemory.clearShown(); HomeVolumes.shared.refresh(); return } // Fork: no es una carpeta
        if let cached = tabMemory.restore(tab: activeTabID, url: currentURL, hidden: showsHiddenFiles) { items = sort(cached) } // Fork: pestaña o carpeta del historial ya leída: al instante
        isLoading = !tabMemory.isShowing(currentURL, hidden: showsHiddenFiles) // Fork: la carpeta que ya se ve se actualiza sin la carga
        let directory = currentURL
        let includesHidden = showsHiddenFiles
        reloadTask = Task { [weak self] in
            // Coalesce bursts from filesystem notifications and rapid navigation.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled else { return }

            let result = await BackgroundWork.run { // Fork: fuera del grupo de hilos de Swift
                Result {
                    let urls = try FileManager.default.contentsOfDirectory(
                        at: directory,
                        // Fetch metadata per entry in FileItem.load instead. Bulk
                        // prefetching can fail the entire listing when a virtual
                        // filesystem entry (such as OrbStack) is unavailable.
                        includingPropertiesForKeys: [],
                        options: includesHidden ? [] : [.skipsHiddenFiles]
                    )
                    return FastDirectoryLoader.items(urls) // Fork: rápido en carpetas con muchos archivos
                }
            }

            guard !Task.isCancelled, let self, self.currentURL == directory else { return }
            self.isLoading = false
            switch result {
            case .success(let loadedItems):
                self.items = self.sort(loadedItems)
                if self.missingFolders.contains(directory.path) { self.missingFolders.remove(directory.path) } // Fork
                self.tabMemory.shown(directory, hidden: includesHidden) // Fork
                self.tabMemory.save(tab: self.activeTabID, url: directory, hidden: includesHidden, items: self.items, history: self.history) // Fork
            case .failure(let error):
                self.tabMemory.discard(tab: self.activeTabID, url: directory); self.items = []; self.tabMemory.clearShown() // Fork: no dejar archivos de esta carpeta ni de la otra pestaña
                if MissingFolders.handle(error, in: self, defaults: self.defaults) { return } // Fork: lo explica la pestaña
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func sortedAgain() { items = sort(items) }

    var displayedItems: [FileItem] {
        WindowsFilter.apply(SystemFiles.filter(searchText.isEmpty ? items : searchResults), for: self) // Fork: sin .DS_Store;: filtros por tipo, fecha y tamaño
    }

    func updateSearch() {
        searchTask?.cancel()
        let parsed = WindowsSearch.parse(searchText.trimmingCharacters(in: .whitespacesAndNewlines)) // Fork: tipo:imagen fecha:hoy tamaño:>10MB
        let query = parsed.text
        guard !query.isEmpty || parsed.filter.isActive else { // Fork
            spotlight.cancel()
            isSearching = false
            searchResults = []
            return
        }
        let origin = currentURL
        let scope = searchScope
        let root = scope == .home ? FileManager.default.homeDirectoryForCurrentUser : HomePage.realFolder(currentURL) // Fork
        let recursive = scope != .folder
        let mode = searchMatchMode
        let searchesContents = searchContents
        let kindFilter = searchKindFilter
        let minimumBytes = Int64(minimumSearchSizeMB) * 1_000_000
        let days = modifiedWithinDays
        let visibleItems = items
        isSearching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let spotlightURLs: [URL]?
            if recursive && !query.isEmpty && self?.usesSpotlight == true && mode == .contains { // Fork: solo filtros = recorrer
                spotlightURLs = await self?.spotlight.search(
                    query: query,
                    root: root,
                    scope: scope,
                    searchesContents: searchesContents
                )
            } else {
                spotlightURLs = nil
            }
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { // Fork: al escribir otra letra se para (antes cada recorrido seguía hasta el final)
                let candidates: [FileItem]
                let usedSpotlightResults = spotlightURLs?.isEmpty == false
                if let spotlightURLs, !spotlightURLs.isEmpty {
                    candidates = spotlightURLs.compactMap(FileItem.load)
                } else if recursive {
                    let keys: [URLResourceKey] = [
                        .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
                        .creationDateKey, .localizedTypeDescriptionKey
                    ]
                    let enumerator = FileManager.default.enumerator(
                        at: scope == .computer ? FileManager.default.homeDirectoryForCurrentUser : root,
                        includingPropertiesForKeys: keys,
                        options: [.skipsHiddenFiles, .skipsPackageDescendants]
                    )
                    var found: [FileItem] = []
                    while let url = enumerator?.nextObject() as? URL {
                        if Task.isCancelled { break }
                        guard query.isEmpty || Self.matches(url.lastPathComponent, query: query, mode: mode) else { continue } // Fork: solo se leen los datos de los que coinciden
                        if let item = FileItem.load(url) { found.append(item) }
                    }
                    candidates = found
                } else {
                    candidates = visibleItems
                }
                let cutoff = days > 0
                    ? Calendar.current.date(byAdding: .day, value: -days, to: Date())
                    : nil
                return candidates.filter { item in
                    if !searchesContents || !usedSpotlightResults {
                        guard query.isEmpty || Self.matches(item.name, query: query, mode: mode) else { return false } // Fork
                    }
                    if kindFilter == .files && item.isDirectory { return false }
                    if kindFilter == .folders && !item.isDirectory { return false }
                    if minimumBytes > 0 && !item.isDirectory && item.size < minimumBytes { return false }
                    if let cutoff, let modified = item.modified, modified < cutoff { return false }
                    if !parsed.filter.matches(item) { return false } // Fork
                    return true
                }
            }
            let results = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() } // Fork
            guard !Task.isCancelled, let self, self.currentURL == origin else { return }
            self.searchResults = self.sort(results)
            self.isSearching = false
        }
    }

    nonisolated static func matches(_ name: String, query: String, mode: SearchMatchMode) -> Bool {
        switch mode {
        case .contains:
            return name.localizedCaseInsensitiveContains(query)
        case .glob:
            let escaped = NSRegularExpression.escapedPattern(for: query)
                .replacingOccurrences(of: "\\*", with: ".*")
                .replacingOccurrences(of: "\\?", with: ".")
            return name.range(of: "^\(escaped)$", options: [.regularExpression, .caseInsensitive]) != nil
        case .regex:
            return name.range(of: query, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// Fork: deja la búsqueda (texto, resultados y el recorrido en marcha).
    func leaveSearch() {
        guard !searchText.isEmpty || isSearching || !searchResults.isEmpty else { return }
        searchText = ""
        updateSearch()
    }

    func saveCurrentSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !savedSearches.contains(query) else { return }
        savedSearches.insert(query, at: 0)
        defaults.set(savedSearches, forKey: "savedSearches")
    }

    func removeSavedSearch(_ query: String) {
        savedSearches.removeAll { $0 == query }
        defaults.set(savedSearches, forKey: "savedSearches")
    }

    func requestSearchFocus() {
        searchFocusToken = UUID()
    }

    func select(_ url: URL, command: Bool = false, shift: Bool = false) {
        if shift, let anchor = selectionAnchor,
           let start = displayedItems.firstIndex(where: { $0.url == anchor }),
           let end = displayedItems.firstIndex(where: { $0.url == url }) {
            selection.formUnion(displayedItems[min(start, end)...max(start, end)].map(\.url))
        } else if command {
            if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
            selectionAnchor = url
        } else {
            selection = [url]
            selectionAnchor = url
        }
    }

    func selectAll() { selection = Set(displayedItems.map(\.url)) }

    func clearSelection() {
        selection.removeAll()
        selectionAnchor = nil
    }

    func beginMarqueeSelection() {
        marqueePreviewURL = selection.count == 1 ? selection.first : nil
        isMarqueeSelecting = true
    }

    func endMarqueeSelection() {
        isMarqueeSelecting = false
        marqueePreviewURL = nil
    }

    func invertSelection() {
        selection = Set(displayedItems.map(\.url)).subtracting(selection)
    }

    func calculateSelectedSizes() {
        let urls = Array(selection)
        guard !urls.isEmpty else { return }
        detailTitle = String(localized: "Calculating Size…")
        detailText = ""
        Task {
            let bytes = await Task.detached { FileOperationManager.totalBytes(of: urls) }.value
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            detailTitle = String(localized: "Selection Size")
            detailText = String(localized: "\(formatter.string(fromByteCount: bytes)) across \(urls.count) items.")
        }
    }

    func calculateChecksums(algorithms: [ChecksumAlgorithm] = [.sha256]) {
        let urls = selection.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        guard !urls.isEmpty else {
            errorMessage = String(localized: "Select one or more regular files to calculate checksums.")
            return
        }
        detailTitle = String(localized: "Calculating Checksums…")
        detailText = ""
        Task {
            let lines = await Task.detached {
                urls.sorted { $0.path < $1.path }.flatMap { url in
                    algorithms.map { algorithm in
                        do {
                            return "\(algorithm.rawValue)  \(try FileActionService.checksum(of: url, algorithm: algorithm))  \(url.lastPathComponent)"
                        } catch {
                            return "\(algorithm.rawValue)  ERROR  \(url.lastPathComponent): \(error.localizedDescription)"
                        }
                    }
                }
            }.value
            detailTitle = "Checksums"
            detailText = lines.joined(separator: "\n")
        }
    }

    func batchRename(pattern: String) {
        var request = BatchRenameRequest()
        request.pattern = pattern
        batchRename(request)
    }

    func batchRename(_ request: BatchRenameRequest) {
        let sources = displayedItems.filter { selection.contains($0.url) }
        guard !sources.isEmpty else { return }
        let targets: [URL]
        do {
            targets = try sources.enumerated().map { offset, item in
                guard let newName = Self.renamedFilename(
                    for: item,
                    request: request,
                    index: request.startIndex + offset
                ) else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                return item.url.deletingLastPathComponent().appendingPathComponent(newName)
            }
            guard Set(targets).count == targets.count else {
                throw CocoaError(.fileWriteFileExists)
            }
            let sourceSet = Set(sources.map(\.url))
            for target in targets where !sourceSet.contains(target) {
                if FileManager.default.fileExists(atPath: target.path) && !sources.contains(where: { CaseRename.isSameItem($0.url, target) }) { // Fork: solo cambian mayúsculas
                    throw CocoaError(.fileWriteFileExists)
                }
            }

            let temporary = sources.map {
                $0.url.deletingLastPathComponent()
                    .appendingPathComponent(".freeloader-rename-\(UUID().uuidString)")
            }
            var staged = 0
            var finalized = 0
            do {
                for index in sources.indices {
                    try FileManager.default.moveItem(at: sources[index].url, to: temporary[index])
                    staged += 1
                }
                for index in sources.indices {
                    try FileManager.default.moveItem(at: temporary[index], to: targets[index])
                    finalized += 1
                }
            } catch {
                for index in 0..<finalized where FileManager.default.fileExists(atPath: targets[index].path) {
                    try? FileManager.default.moveItem(at: targets[index], to: sources[index].url)
                }
                for index in 0..<staged where FileManager.default.fileExists(atPath: temporary[index].path) {
                    try? FileManager.default.moveItem(at: temporary[index], to: sources[index].url)
                }
                throw error
            }
            reload()
            selection = Set(targets)
            registerUndo { [weak self] in
                SafeUndo.rename(sources.indices.map { (from: targets[$0], to: sources[$0].url) }) // Fork: también los intercambios (a↔b)
                self?.reload()
            }
        } catch {
            errorMessage = String(localized: "Batch rename was rolled back: \(error.localizedDescription)")
        }
    }

    nonisolated static func renamedFilename(
        for item: FileItem,
        request: BatchRenameRequest,
        index: Int
    ) -> String? {
        let originalExtension = item.url.pathExtension
        var stem = item.url.deletingPathExtension().lastPathComponent
        if !request.find.isEmpty {
            stem = stem.replacingOccurrences(of: request.find, with: request.replacement)
        }
        switch request.letterCase {
        case .unchanged: break
        case .lowercase: stem = stem.lowercased()
        case .uppercase: stem = stem.uppercased()
        case .title: stem = stem.capitalized
        }
        let chosenExtension = request.extensionOverride
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let ext = chosenExtension.isEmpty ? originalExtension : chosenExtension
        var name = request.pattern
            .replacingOccurrences(of: "{name}", with: stem)
            .replacingOccurrences(of: "{index}", with: String(index))
            .replacingOccurrences(of: "{ext}", with: ext)
        if !ext.isEmpty && !BatchRenamePattern.hasExtension(request.pattern) { // Fork: «Informe v1.2.pdf» perdía la extensión
            name += ".\(ext)"
        }
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return name
    }

    func createSymbolicLinks() {
        let sources = Array(selection)
        guard !sources.isEmpty else { return }
        var links: [URL] = []
        do {
            for source in sources {
                let desired = currentURL.appendingPathComponent("\(source.lastPathComponent) link")
                let link = FileOperationManager.uniqueDestination(for: desired, in: currentURL)
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
                links.append(link)
            }
            reload()
            selection = Set(links)
            registerUndo { [weak self] in
                self?.undoCreation(links) // Fork: SafeUndo
            }
        } catch {
            links.forEach { try? FileManager.default.removeItem(at: $0) }
            errorMessage = error.localizedDescription
        }
    }

    func createAliases() {
        let sources = Array(selection)
        guard !sources.isEmpty else { return }
        var aliases: [URL] = []
        do {
            for source in sources {
                let desired = currentURL.appendingPathComponent("\(source.lastPathComponent) alias")
                let alias = FileOperationManager.uniqueDestination(for: desired, in: currentURL)
                let data = try source.bookmarkData(options: .suitableForBookmarkFile)
                try URL.writeBookmarkData(data, to: alias)
                aliases.append(alias)
            }
            reload()
            selection = Set(aliases)
            registerUndo { [weak self] in
                self?.undoCreation(aliases) // Fork: SafeUndo
            }
        } catch {
            aliases.forEach { try? FileManager.default.removeItem(at: $0) }
            errorMessage = String(localized: "Couldn’t create the alias: \(error.localizedDescription)")
        }
    }

    func createFile(from template: FileTemplate) {
        let desired = currentURL.appendingPathComponent(template.suggestedFilename)
        let destination = FileOperationManager.uniqueDestination(for: desired, in: currentURL)
        do {
            try template.contents.write(to: destination, options: .atomic)
            reload()
            selection = [destination]
            if WindowsExplorer.isOn(WindowsExplorer.newItemsInlineKey) { WindowsNewItem.startRenaming(destination, in: self) } // Fork: nombre listo para escribir
            registerUndo { [weak self] in
                self?.undoCreation([destination]) // Fork: SafeUndo
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func applyTagsFromPrompt() {
        let tags = tagText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            for url in selection {
                try FileActionService.setFinderTags(tags, on: url)
            }
            reload()
        } catch {
            errorMessage = String(localized: "Couldn’t update tags: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func showHiddenFilesTemporarily(for time: Duration = .seconds(30)) -> Bool {
        if showsHiddenFiles { return false } // Fork: ya se ven porque la persona los activó: no ocultarlos después
        showsHiddenFiles = true
        reload()
        Task {
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            showsHiddenFiles = false
            reload()
        }
        return true
    }

    func createArchiveFromSelection() {
        let sources = displayedItems.filter { selection.contains($0.url) }.map(\.url)
        guard !sources.isEmpty else { return }
        let baseName = sources.count == 1 ? (FileItem.isNavigableDirectory(sources[0]) && !["app"].contains(sources[0].pathExtension) ? sources[0] : sources[0].deletingPathExtension()).lastPathComponent : "Archive" // Fork: la carpeta «v1.2» no es «v1.zip»
        let desired = currentURL.appendingPathComponent("\(baseName).zip")
        let destination = FileOperationManager.uniqueDestination(for: desired, in: currentURL)
        if ArchiveWork.compress(sources, to: destination, in: self) { return } // Fork: con progreso y Cancelar
        detailTitle = String(localized: "Creating Archive…")
        detailText = ""
        Task {
            do {
                try await Task.detached {
                    try ArchiveService.createZip(from: sources, at: destination)
                }.value
                detailTitle = nil
                reload()
                selection = [destination]
                registerUndo { [weak self] in
                    self?.undoCreation([destination]) // Fork: SafeUndo
                }
            } catch {
                detailTitle = nil
                errorMessage = String(localized: "Couldn’t create the archive: \(error.localizedDescription)")
            }
        }
    }

    func extractSelectedArchives() {
        let archives = selection.filter(ArchiveService.isArchive)
        guard !archives.isEmpty else { return }
        if ArchiveWork.extract(archives.sorted { $0.path < $1.path }, in: self) { return } // Fork: con progreso y Cancelar
        detailTitle = String(localized: "Extracting Archive…")
        detailText = ""
        Task {
            var destinations: [URL] = []
            do {
                for archive in archives {
                    let stem = ArchiveFormats.folderName(for: archive) // Fork: «x.tar.gz» → «x»
                    let desired = currentURL.appendingPathComponent(stem)
                    let destination = FileOperationManager.uniqueDestination(for: desired, in: currentURL)
                    try await Task.detached {
                        try ArchiveService.extract(archive, to: destination)
                    }.value
                    destinations.append(destination)
                }
                detailTitle = nil
                reload()
                selection = Set(destinations)
                registerUndo { [weak self] in
                    self?.undoCreation(destinations) // Fork: SafeUndo
                }
            } catch {
                destinations.forEach { try? FileManager.default.removeItem(at: $0) }
                detailTitle = nil
                errorMessage = String(localized: "Couldn’t extract the archive: \(error.localizedDescription)")
            }
        }
    }

    private func sort(_ input: [FileItem]) -> [FileItem] {
        let foldersFirst = AddedDate.foldersFirst(sortCriteria, defaults) // Fork
        return input.sorted { lhs, rhs in
            if foldersFirst, lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            for criterion in sortCriteria {
                let order = compare(lhs, rhs, by: criterion.field)
                if order != .orderedSame {
                    return criterion.ascending ? order == .orderedAscending : order == .orderedDescending
                }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func compare(_ lhs: FileItem, _ rhs: FileItem, by field: SortField) -> ComparisonResult {
        switch field {
        case .name: return lhs.name.localizedStandardCompare(rhs.name)
        case .kind: return lhs.kind.localizedStandardCompare(rhs.kind)
        case .size: let l = FolderSizeSort.size(lhs), r = FolderSizeSort.size(rhs); return l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending) // Fork: carpetas con su tamaño calculado
        case .modified: return compare(lhs.modified, rhs.modified)
        case .created: return compare(lhs.created, rhs.created)
        case .added: return compare(lhs.added, rhs.added) // Fork
        }
    }

    private func compare(_ lhs: Date?, _ rhs: Date?) -> ComparisonResult {
        guard let lhs, let rhs else {
            if lhs == nil && rhs == nil { return .orderedSame }
            return lhs == nil ? .orderedAscending : .orderedDescending
        }
        return lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
    }

    func open(_ item: FileItem) {
        if PackageOpen.open(item) || CommandFile.open(item) { return } // Fork: una .app se ejecuta, no se entra en ella
        if item.isDirectory { navigate(to: item.url) }
        else if !FileContentType.open(item) && !WindowsOpen.open(item) { NSWorkspace.shared.open(item.url) } // Fork: sin extensión, según su contenido; sin app, «¿Cómo quieres abrirlo?»
    }

    func cutSelection() {
        guard !selection.isEmpty else { return } // Fork: sin nada elegido no se vacía el portapapeles
        clipboard = Array(selection)
        clipboardIsCut = true
        cutItems = selection
    }

    func copySelection() {
        guard !selection.isEmpty else { return } // Fork: sin nada elegido no se vacía el portapapeles
        clipboard = Array(selection)
        clipboardIsCut = false
        cutItems.removeAll()
    }

    func paste(into destination: URL, operations: FileOperationManager) async {
        let sources = clipboard
        let move = clipboardIsCut
        guard !sources.isEmpty, !HomePage.blocks(destination, in: self) else { return } // Fork
        let results = await transfer(sources: sources, destination: destination, move: move, operations: operations) // Fork: lo pegado queda seleccionado
        if move && clipboard == sources { // Fork: no borrar lo que se cortó mientras se movía
            clipboard.removeAll()
            clipboardIsCut = false
            cutItems.removeAll()
        }
        reload()
        WindowsSelection.selectPasted(results, in: self) // Fork
    }

    func pasteAsLinks(into destination: URL, symbolic: Bool) {
        let sources = clipboard
        guard !sources.isEmpty, !HomePage.blocks(destination, in: self) else { return } // Fork
        var created: [URL] = []
        do {
            for source in sources {
                if symbolic {
                    let desired = destination.appendingPathComponent(source.lastPathComponent)
                    let link = FileOperationManager.uniqueDestination(for: desired, in: destination)
                    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
                    created.append(link)
                } else {
                    let desired = destination.appendingPathComponent("\(source.lastPathComponent) alias")
                    let alias = FileOperationManager.uniqueDestination(for: desired, in: destination)
                    let data = try source.bookmarkData(options: .suitableForBookmarkFile)
                    try URL.writeBookmarkData(data, to: alias)
                    created.append(alias)
                }
            }
            reload()
            selection = Set(created)
            registerUndo { [weak self] in
                self?.undoCreation(created) // Fork: SafeUndo
            }
        } catch {
            created.forEach { try? FileManager.default.removeItem(at: $0) }
            errorMessage = String(localized: "Couldn’t paste the link: \(error.localizedDescription)")
        }
    }

    func requestNewFile() { showsNewFilePrompt = true }

    func createFile(named name: String) {
        guard let url = validatedNewItemURL(named: name) else { return }
        guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
            errorMessage = String(localized: "The file could not be created.")
            return
        }
        reload()
        selection = [url]
        registerUndo { [weak self] in
            self?.undoCreation([url]) // Fork: SafeUndo
        }
    }

    func createFolder(named name: String) {
        guard let url = validatedNewItemURL(named: name) else { return }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            reload()
            selection = [url]
            registerUndo { [weak self] in
                self?.undoCreation([url]) // Fork: SafeUndo
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func rename(_ url: URL, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            errorMessage = String(localized: "Enter a name without a slash.")
            return
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        guard target != url else { renameTarget = nil; return }
        guard WindowsRename.confirmRename(url, to: trimmed) else { return } // Fork: aviso al cambiar la extensión
        guard !FileManager.default.fileExists(atPath: target.path) || CaseRename.isSameItem(url, target) else { // Fork: solo cambian mayúsculas
            errorMessage = String(localized: "An item named “\(trimmed)” already exists.")
            return
        }
        do {
            try CaseRename.move(url, to: target) // Fork
            renameTarget = nil
            reload()
            selection = [target]
            registerUndo { [weak self] in
                try? CaseRename.move(target, to: url) // Fork
                self?.reload()
                self?.selection = [url]
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func duplicateSelection(using operations: FileOperationManager) async {
        let sources = Array(selection)
        guard !sources.isEmpty else { return }
        let results = await operations.perform(
            sources: sources,
            destination: currentURL,
            move: false,
            policy: .keepBoth
        )
        reload()
        selection = Set(results.map(\.destination))
        registerUndo { [weak self] in
            self?.undoCreation(results.map(\.destination)) // Fork: SafeUndo
        }
    }

    func revealSelectionInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(Array(selection))
    }

    func showInfoForSelection() {
        guard let url = selection.first else { return }
        itemForInfo = items.first { $0.url == url } ?? FileItem.load(url)
    }

    func toggleHiddenFiles() {
        showsHiddenFiles.toggle()
        reload()
    }

    func undoLastAction() {
        undoActions.popLast()?()
        objectWillChange.send()
    }

    func registerUndo(_ action: @escaping () -> Void) { // Fork: sin «private» (ArchiveWork)
        undoActions.append(action)
        objectWillChange.send()
    }

    private func validatedNewItemURL(named name: String) -> URL? {
        if HomePage.blocks(currentURL, in: self) { return nil } // Fork
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            errorMessage = String(localized: "Enter a name without a slash.")
            return nil
        }
        let url = currentURL.appendingPathComponent(trimmed)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = String(localized: "An item named “\(trimmed)” already exists.")
            return nil
        }
        return url
    }

    private func syncActiveTab() {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        tabs[index].url = currentURL
        tabs[index].history = history
        tabs[index].historyIndex = historyIndex
        persistTabs()
    }

    private func persistTabs() {
        guard persistsSession else { return }
        defaults.set(tabs.map { $0.url.path }, forKey: "openTabPaths")
        defaults.set(
            tabs.filter(\.isPinned).map { $0.url.path },
            forKey: "pinnedTabPaths"
        )
        defaults.set(
            tabs.firstIndex(where: { $0.id == activeTabID }) ?? 0,
            forKey: "activeTabIndex"
        )
    }

    private func recordRecent(_ url: URL) {
        if HomePage.isHome(url) { return } // Fork
        recentLocations.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        recentLocations.insert(url, at: 0)
        if recentLocations.count > 15 { recentLocations.removeLast(recentLocations.count - 15) }
        defaults.set(recentLocations.map(\.path), forKey: "recentLocationPaths")
    }

    func saveViewPreferences() {
        if HomePage.isHome(currentURL) { return } // Fork: la página no tiene vista propia
        if WindowsFolderViews.skipsSave(for: self) { return } // Fork: la vista puesta por una regla no es propia
        let preference = currentViewPreference()
        guard let data = try? JSONEncoder().encode(preference) else { return }
        defaults.set(data, forKey: viewPreferenceKey(for: currentURL))
    }

    private func currentViewPreference() -> FolderViewPreference {
        FolderViewPreference(
            viewMode: viewMode.rawValue,
            showsKind: showsKindColumn,
            showsSize: showsSizeColumn,
            showsModified: showsModifiedColumn,
            sortFields: sortCriteria.map { $0.field.rawValue },
            sortAscending: sortCriteria.map(\.ascending)
        )
    }

    private func restoreViewPreferences(for url: URL) {
        WindowsFolderViews.restoreIconSize(for: url, in: self) // Fork: tamaño de iconos por carpeta
        guard let data = defaults.data(forKey: viewPreferenceKey(for: url)),
              let preference = try? JSONDecoder().decode(FolderViewPreference.self, from: data) else {
            WindowsFolderViews.applyDefault(for: url, in: self) // Fork: regla de la carpeta superior o vista de su tipo, como Windows
            return
        }
        viewMode = FileViewMode(rawValue: preference.viewMode) ?? .list
        showsKindColumn = preference.showsKind
        showsSizeColumn = preference.showsSize
        showsModifiedColumn = preference.showsModified
        let restoredSort = zip(preference.sortFields, preference.sortAscending).compactMap { field, ascending in
            SortField.allCases.first { $0.rawValue == field }
                .map { SortCriterion(field: $0, ascending: ascending) }
        }
        if !restoredSort.isEmpty { sortCriteria = restoredSort }
    }

    /// Fork: una carpeta sin vista guardada heredaba la de la siguiente al volver (lista → Papelera
    /// en iconos → volver = iconos). Al salir de ella se guarda la vista que tenía.
    private func rememberViewBeforeLeaving() {
        guard FolderViewConsistency.isOn(defaults), defaults.data(forKey: viewPreferenceKey(for: currentURL)) == nil else { return }
        saveViewPreferences()
    }

    private func viewPreferenceKey(for url: URL) -> String {
        "folderViewPreference.\(url.standardizedFileURL.path)"
    }

    func moveSelectionToTrash() {
        let urls = Array(selection)
        guard !urls.isEmpty else { return }
        if TrashDelete.handle(urls, model: self) { return } // Fork: dentro de la Papelera, borrar para siempre
        guard BehaviorSettings.confirmTrash(count: urls.count) else { return } // Fork
        let nextSelection = WindowsSelection.selectionAfterDelete(urls, in: self) // Fork: como Windows, queda seleccionado el siguiente

        NSWorkspace.shared.recycle(urls) { [weak self] trashedURLs, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.errorMessage = String(localized: "Couldn’t move the selected items to the Trash: \(error.localizedDescription)")
                    return
                }
                self.selection.subtract(urls)
                if let nextSelection { self.selection = [nextSelection]; WindowsSelection.reveal(nextSelection, in: self) } // Fork
                self.cutItems.subtract(urls)
                self.reload()
                self.registerUndo { [weak self] in
                    for (original, trashed) in trashedURLs {
                        try? FileManager.default.moveItem(at: trashed, to: original)
                    }
                    self?.reload()
                }
            }
        }
    }

    @discardableResult
    func transfer(
        sources: [URL],
        destination: URL,
        move: Bool,
        operations: FileOperationManager
    ) async -> [FileTransferResult] {
        let results = await operations.perform(sources: sources, destination: destination, move: move)
        reload()
        guard !results.isEmpty else { return [] }
        registerUndo { [weak self] in
            self?.undoTransfer(results) // Fork: SafeUndo
        }
        return results
    }

    var favorites: [FavoriteLocation] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let builtIn = [
            FavoriteLocation(url: home, title: String(localized: "Home"), icon: "house", isBuiltIn: true),
            FavoriteLocation(url: home.appendingPathComponent("Desktop"), title: String(localized: "Desktop"),
                             icon: "menubar.dock.rectangle", isBuiltIn: true),
            FavoriteLocation(url: home.appendingPathComponent("Documents"), title: String(localized: "Documents"),
                             icon: "doc", isBuiltIn: true),
            FavoriteLocation(url: home.appendingPathComponent("Downloads"), title: String(localized: "Downloads"),
                             icon: "arrow.down.circle", isBuiltIn: true)
        ]
        let locations = builtIn + customFavorites.map {
            FavoriteLocation(url: $0, title: $0.lastPathComponent, icon: "folder", isBuiltIn: false)
        }
        var remaining = locations
        var ordered: [FavoriteLocation] = []
        for path in favoriteOrderPaths {
            if let index = remaining.firstIndex(where: { $0.url.standardizedFileURL.path == path }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        return FavoritesSettings.visible(ordered + remaining)
    }

    /// Fork: Ajustes → Favoritos cambió la lista guardada.
    private func reloadFavoritesFromSettings() {
        customFavorites = defaults.stringArray(forKey: "customFavoritePaths")?.map(Self.storedDirectoryURL) ?? []
        favoriteOrderPaths = defaults.stringArray(forKey: "favoriteOrderPaths") ?? []
        objectWillChange.send()
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        var ordered = favorites
        guard source.allSatisfy({ ordered.indices.contains($0) }),
              (0...ordered.count).contains(destination) else { return }
        ordered.move(fromOffsets: source, toOffset: destination)
        favoriteOrderPaths = ordered.map { $0.url.standardizedFileURL.path }
        defaults.set(favoriteOrderPaths, forKey: "favoriteOrderPaths")
    }

    func moveFavorite(_ url: URL, by offset: Int) {
        guard let index = favorites.firstIndex(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }),
              favorites.indices.contains(index + offset) else { return }
        moveFavorites(from: IndexSet(integer: index), to: offset > 0 ? index + offset + 1 : index + offset)
    }

    @discardableResult
    func addFavorite(_ url: URL) -> Bool {
        let candidate = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            errorMessage = "Only folders can be added to Favorites."
            return false
        }

        let builtIn = Set([
            FileManager.default.homeDirectoryForCurrentUser,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        ].map(\.standardizedFileURL))
        guard !builtIn.contains(candidate), !customFavorites.contains(candidate) else { return true }

        customFavorites.append(candidate)
        defaults.set(customFavorites.map(\.path), forKey: "customFavoritePaths")
        favoriteViewPreferences[candidate.path] = currentViewPreference()
        persistFavoriteViewPreferences()
        return true
    }

    func removeFavorite(_ url: URL) {
        customFavorites.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        defaults.set(customFavorites.map(\.path), forKey: "customFavoritePaths")
        favoriteOrderPaths.removeAll { $0 == url.standardizedFileURL.path }
        defaults.set(favoriteOrderPaths, forKey: "favoriteOrderPaths")
        favoriteViewPreferences.removeValue(forKey: url.standardizedFileURL.path)
        persistFavoriteViewPreferences()
    }

    func navigateToFavorite(_ url: URL) {
        let candidate = url.standardizedFileURL
        navigate(to: candidate)
        if let preference = favoriteViewPreferences[candidate.path], !FolderViewConsistency.isOn(defaults) { // Fork
            applyViewPreference(preference)
        }
    }

    func updateFavoriteView(_ url: URL) {
        let candidate = url.standardizedFileURL
        guard customFavorites.contains(candidate) else { return }
        favoriteViewPreferences[candidate.path] = currentViewPreference()
        persistFavoriteViewPreferences()
    }

    func favoriteHasSavedView(_ url: URL) -> Bool {
        favoriteViewPreferences[url.standardizedFileURL.path] != nil
    }

    private func persistFavoriteViewPreferences() {
        guard let data = try? JSONEncoder().encode(favoriteViewPreferences) else { return }
        defaults.set(data, forKey: "favoriteViewPreferences")
    }

    private func applyViewPreference(_ preference: FolderViewPreference) {
        viewMode = FileViewMode(rawValue: preference.viewMode) ?? .list
        showsKindColumn = preference.showsKind
        showsSizeColumn = preference.showsSize
        showsModifiedColumn = preference.showsModified
        let restoredSort = zip(preference.sortFields, preference.sortAscending).compactMap { field, ascending in
            SortField.allCases.first { $0.rawValue == field }
                .map { SortCriterion(field: $0, ascending: ascending) }
        }
        if !restoredSort.isEmpty { sortCriteria = restoredSort }
    }

    private func recordRecentServer(_ url: URL) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        // Authentication belongs to macOS and Keychain, never UserDefaults.
        components.user = nil
        components.password = nil
        guard let sanitized = components.url?.absoluteString else { return }
        recentServers.removeAll { $0.caseInsensitiveCompare(sanitized) == .orderedSame }
        recentServers.insert(sanitized, at: 0)
        if recentServers.count > 10 {
            recentServers.removeLast(recentServers.count - 10)
        }
        defaults.set(recentServers, forKey: "recentSMBServers")
    }
}

private enum NetworkShareService {
    enum MountError: LocalizedError {
        case invalidAddress
        case passwordInAddress
        case failed(Int32)
        case noMountPoint

        var errorDescription: String? {
            switch self {
            case .invalidAddress:
                return String(localized: "Enter an SMB address such as smb://server/share.")
            case .passwordInAddress:
                return String(localized: "Leave the password out of the address. macOS will ask for it securely.")
            case .failed(let status):
                if status > 0 {
                    return String(cString: strerror(status))
                }
                return (SecCopyErrorMessageString(OSStatus(status), nil) as String?)
                    ?? String(localized: "The server returned error \(status).")
            case .noMountPoint:
                return String(localized: "macOS connected but did not return a mounted share.")
            }
        }
    }

    static func smbURL(from input: String) throws -> URL {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw MountError.invalidAddress }
        if !value.contains("://") {
            value = "smb://" + value
        }
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "smb",
              components.host?.isEmpty == false,
              let url = components.url else {
            throw MountError.invalidAddress
        }
        guard components.password == nil else { throw MountError.passwordInAddress }
        return url
    }

    static func mount(_ url: URL) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            var returnedMountPoints: Unmanaged<CFArray>?
            let openOptions = NSMutableDictionary(
                object: "AllowUI",
                forKey: "UIOption" as NSString
            )
            let status = NetFSMountURLSync(
                url as CFURL,
                nil,
                nil,
                nil,
                openOptions,
                nil,
                &returnedMountPoints
            )
            if status == userCanceledErr {
                throw CancellationError()
            }
            guard status == 0 else { throw MountError.failed(status) }
            guard let values = returnedMountPoints?.takeRetainedValue() as? [String] else {
                return []
            }
            return values.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }.value
    }
}
