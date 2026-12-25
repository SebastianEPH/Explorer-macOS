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
