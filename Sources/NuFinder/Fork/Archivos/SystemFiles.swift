import AppKit
import SwiftUI

/// Fork: con «Mostrar archivos ocultos» salían también los archivos que macOS crea para sí mismo
/// (`.DS_Store` guarda la vista de la carpeta del Finder, `.localized` traduce el nombre de la carpeta,
/// `._foto.jpg` son los datos extra de macOS en discos exFAT…). No son tuyos: se ocultan siempre,
/// también con los ocultos a la vista, como hace el Explorador de Windows con los archivos del sistema.
/// La lista se puede cambiar. `files.hideSystemFiles` apagado = original.
enum SystemFiles {
    static let key = "files.hideSystemFiles"
    static let namesKey = "files.systemFileNames"
    /// «._*» = cualquier nombre que empiece por «._».
    static let defaultNames = ".DS_Store, .localized, ._*, Icon\r, .Spotlight-V100, .fseventsd, .TemporaryItems, .DocumentRevisions-V100, .VolumeIcon.icns, .apdisk"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    static func patterns(_ defaults: UserDefaults = .standard) -> [String] {
        (defaults.string(forKey: namesKey) ?? defaultNames)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func matches(_ name: String, patterns: [String]) -> Bool {
        patterns.contains { p in
            p.hasSuffix("*") ? name.hasPrefix(String(p.dropLast())) : name == p
        }
    }

    /// «Ver → Archivos protegidos del sistema» (como Windows): muestra u oculta y redibuja todas las ventanas.
    @MainActor
    static func toggleShown(_ defaults: UserDefaults = .standard) {
        defaults.set(!isOn(defaults), forKey: key)
        for window in NSApp.windows { KeyWindowFocus.shared.browser(for: window)?.objectWillChange.send() }
    }

    /// Enganche en `BrowserModel.displayedItems`.
    static func filter(_ items: [FileItem], _ defaults: UserDefaults = .standard) -> [FileItem] {
        guard isOn(defaults) else { return items }
        let list = patterns(defaults)
        return items.filter { !matches($0.name, patterns: list) }
    }
}

struct SystemFilesToggle: View {
    @AppStorage(SystemFiles.key) private var on = false
    @AppStorage(SystemFiles.namesKey) private var names = SystemFiles.defaultNames

    var body: some View {
        Toggle(isOn: $on) {
            Label("Always hide macOS system files", systemImage: "doc.badge.gearshape")
            Text("Files macOS creates for itself, like .DS_Store (Finder’s view of the folder) and .localized (the folder’s translated name), never show, even with hidden files visible. Off: they show with hidden files, as before.")
        }
        if on {
            TextField("Files to hide (comma separated, * at the end = starts with)", text: $names)
                .font(.callout.monospaced())
            Button("Restore the list") { names = SystemFiles.defaultNames }
                .disabled(names == SystemFiles.defaultNames)
        }
        HStack(spacing: 10) {
            ForEach([".gitignore", ".DS_Store", ".localized"], id: \.self) { name in
                let hidden = on && SystemFiles.matches(name, patterns: SystemFiles.patterns())
                Label(name, systemImage: "doc").font(.caption.monospaced())
                    .strikethrough(hidden).opacity(hidden ? 0.35 : 1)
            }
        }
        .accessibilityHidden(true)
    }
}
