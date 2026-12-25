import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
