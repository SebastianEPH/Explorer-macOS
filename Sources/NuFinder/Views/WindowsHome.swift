import AppKit
import SwiftUI

/// Fork: «Este Mac» como el Inicio de Windows 11: además de favoritos y discos, «Carpetas
/// frecuentes» (las que más abres en Explorer) y «Archivos recientes» (los abiertos con cualquier
/// app en las últimas semanas, según Spotlight, como hace Windows con su lista de recientes).
/// `home.showsFrequent` / `home.showsRecent` apagados = original.
@MainActor
final class WindowsHome: ObservableObject {
    static let shared = WindowsHome()
    static let frequentKey = "home.showsFrequent"
    static let recentKey = "home.showsRecent"
    static let visitsKey = "home.visits"           // ruta → veces
    static let hiddenRecentKey = "home.hiddenRecent"

    struct Recent: Identifiable, Equatable {
        let url: URL
        let lastUsed: Date
        var id: URL { url }
    }

    @Published private(set) var recent: [Recent] = []
    @Published private(set) var isLoading = false
    private var loadedAt: Date?

    /// Sustituible en pruebas (no consultar Spotlight de verdad).
    nonisolated(unsafe) static var finder: @Sendable (Int) -> [Recent] = { days in WindowsHome.spotlightRecent(days: days) }

    // MARK: Carpetas frecuentes

    static func recordVisit(_ url: URL, _ defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: frequentKey), !HomePage.isHome(url) else { return }
        var visits = defaults.dictionary(forKey: visitsKey) as? [String: Int] ?? [:]
        visits[url.standardizedFileURL.path, default: 0] += 1
        if visits.count > 300 { // no crecer sin límite: se quedan las 200 más usadas
            visits = Dictionary(uniqueKeysWithValues: visits.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
        }
        defaults.set(visits, forKey: visitsKey)
    }

    static func frequent(limit: Int = 8, _ defaults: UserDefaults = .standard,
                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [URL] {
        let visits = defaults.dictionary(forKey: visitsKey) as? [String: Int] ?? [:]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return visits.filter { $0.value >= 2 && $0.key != home && $0.key != "/" }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key).filter(exists).prefix(limit).map { URL(fileURLWithPath: $0) }
    }

    static func forgetFrequent(_ url: URL, _ defaults: UserDefaults = .standard) {
        var visits = defaults.dictionary(forKey: visitsKey) as? [String: Int] ?? [:]
        visits[url.standardizedFileURL.path] = nil
        defaults.set(visits, forKey: visitsKey)
    }

    // MARK: Archivos recientes

    func refresh(force: Bool = false) {
        guard UserDefaults.standard.bool(forKey: Self.recentKey), !isLoading else { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 60 { return }
        isLoading = true
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenRecentKey) ?? [])
        Task.detached(priority: .utility) {
            let found = WindowsHome.finder(21).filter { !hidden.contains($0.url.path) }
            await MainActor.run {
                self.recent = Array(found.prefix(20))
                self.isLoading = false
                self.loadedAt = Date()
            }
        }
    }

    func remove(_ url: URL) {
        var hidden = UserDefaults.standard.stringArray(forKey: Self.hiddenRecentKey) ?? []
        hidden.append(url.path)
        UserDefaults.standard.set(Array(hidden.suffix(500)), forKey: Self.hiddenRecentKey)
        recent.removeAll { $0.url == url }
    }

    /// Archivos de la carpeta personal usados en los últimos `days` días (sin carpetas, apps ni ~/Library).
    nonisolated static func spotlightRecent(days: Int) -> [Recent] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-onlyin", NSHomeDirectory(),
                             "kMDItemLastUsedDate >= $time.today(-\(days)) && kMDItemContentType != public.folder && kMDItemContentTypeTree != com.apple.application"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let library = NSHomeDirectory() + "/Library/"
        let paths = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix(library) && !$0.split(separator: "/").contains { $0.hasPrefix(".") } }
            .prefix(400)
        return paths.compactMap { path -> Recent? in
            guard let item = MDItemCreate(nil, path as CFString),
                  let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { return nil }
            return Recent(url: URL(fileURLWithPath: path), lastUsed: date)
        }
        .sorted { $0.lastUsed > $1.lastUsed }
    }
}

/// Las secciones nuevas, debajo de favoritos y discos (una línea en `HomePageView`).
struct WindowsHomeSections: View {
    @EnvironmentObject private var browser: BrowserModel
    @ObservedObject private var home = WindowsHome.shared
    @AppStorage(WindowsHome.frequentKey) private var showsFrequent = false
    @AppStorage(WindowsHome.recentKey) private var showsRecent = false
    @AppStorage(HomePage.tileWidthKey) private var tileWidth = HomePage.defaultTileWidth
    @State private var frequent: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if showsFrequent && !frequent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Frequent folders").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 12)], spacing: 12) {
                        ForEach(frequent, id: \.self) { url in
                            HomeTile(symbol: "folder", name: url.lastPathComponent,
                                     detail: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath) {
                                browser.navigate(to: url)
                            }
                            .contextMenu {
                                Button("Open in New Tab") { browser.newTab(at: url) }
                                Button("Open in New Window") { WindowService.open(at: url) }
                                Divider()
                                Button("Pin to Favorites") { _ = browser.addFavorite(url) }
                                Button("Remove from Frequent folders") { WindowsHome.forgetFrequent(url); reloadFrequent() }
                            }
                        }
                    }
                }
            }
            if showsRecent {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Recent files").font(.headline)
                        if home.isLoading { ProgressView().controlSize(.small) }
                    }
                    if home.recent.isEmpty && !home.isLoading {
                        Text("Files you open will appear here.").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(home.recent) { entry in
                        RecentFileRow(entry: entry)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { reloadFrequent(); home.refresh() }
    }

    private func reloadFrequent() { frequent = WindowsHome.frequent() }
}

private struct RecentFileRow: View {
    @EnvironmentObject private var browser: BrowserModel
    let entry: WindowsHome.Recent
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: IconCache.icon(for: FileItem.load(entry.url) ?? placeholder, size: 22))
                .resizable().frame(width: 22, height: 22)
            Text(verbatim: entry.url.lastPathComponent).lineLimit(1)
            Spacer(minLength: 12)
            Text(entry.lastUsed, format: .dateTime.day().month().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
            Text(verbatim: (entry.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(width: 220, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(hovering ? 0.10 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { if let item = FileItem.load(entry.url) { browser.open(item) } }
        .contextMenu {
            Button("Open") { if let item = FileItem.load(entry.url) { browser.open(item) } }
            Button("Open file location") { openLocation() }
            Button("Copy Path") { FileActionService.copyPaths([entry.url]) }
            Divider()
            Button("Remove from Recent files") { WindowsHome.shared.remove(entry.url) }
        }
    }

    private var placeholder: FileItem {
        FileItem(url: entry.url, name: entry.url.lastPathComponent, isDirectory: false, isSymbolicLink: false,
                 size: 0, modified: nil, created: nil, kind: "")
    }

    /// «Abrir ubicación del archivo» de Windows: su carpeta, con el archivo seleccionado.
    private func openLocation() {
        browser.navigate(to: entry.url.deletingLastPathComponent())
        browser.selection = [entry.url]
        WindowsSelection.reveal(entry.url, in: browser)
    }
}

struct WindowsHomeSection: View {
    @AppStorage(WindowsHome.frequentKey) private var showsFrequent = false
    @AppStorage(WindowsHome.recentKey) private var showsRecent = false

    var body: some View {
        Section {
            Toggle(isOn: $showsFrequent) {
                Label("Frequent folders", systemImage: "clock.arrow.circlepath")
                Text("The folders you open most in Explorer, like Quick access in Windows. Right-click one to pin it to Favorites or remove it. Off: not shown and not counted.")
            }
            Toggle(isOn: $showsRecent) {
                Label("Recent files", systemImage: "doc.badge.clock")
                Text("Files in your home folder opened in the last three weeks with any app (Spotlight knows them), newest first, like Windows. Double-click opens; right-click → “Open file location”. Off: not shown.")
            }
            SettingsPreviewBox(title: "Preview: This Mac") {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Favorites · Disks", systemImage: "star").font(.caption)
                    if showsFrequent { Label("Frequent folders: Invoices, Photos, Projects", systemImage: "folder").font(.caption) }
                    if showsRecent { Label("Recent files: report.pdf · today 10:24", systemImage: "doc").font(.caption) }
                }
            }
        } header: { Text("Like Windows Home") }
    }
}
