import Foundation
import SwiftUI

/// Fork: arriba (pestaña y ruta) salían los nombres reales del disco: «.Trash» en la Papelera,
/// «.Trashes» en otros discos. Ahora se usa el nombre que enseña macOS (`displayName`): «Papelera»,
/// carpetas del sistema traducidas («Descargas», «Aplicaciones»…). Las papeleras de otros discos,
/// que macOS no traduce, también salen como «Papelera». `view.friendlyFolderNames` apagado = original.
enum FolderDisplayName {
    static let key = "view.friendlyFolderNames"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    static func name(for url: URL, defaults: UserDefaults = .standard) -> String {
        let raw = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        guard isOn(defaults), url.isFileURL, url.path != "/" else { return raw }
        if TrashBar.isTrashFolder(url) || raw == ".Trash" || raw == ".Trashes" { return String(localized: "Trash") }
        let shown = FileManager.default.displayName(atPath: url.path)
        return shown.isEmpty ? raw : shown
    }
}

struct FolderDisplayNameToggle: View {
    @AppStorage(FolderDisplayName.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Friendly folder names on top", systemImage: "character.cursor.ibeam")
            Text("The tab and the path show “Trash”, “Downloads”, “Applications”… as macOS names them, instead of “.Trash” or the name on disk. Off: the name on disk, as before.")
        }
        HStack(spacing: 6) {
            Image(systemName: "trash").foregroundStyle(.secondary)
            Text(on ? String(localized: "Trash") : ".Trash").font(.callout.monospaced())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.secondary.opacity(0.12), in: Capsule())
        .accessibilityHidden(true)
    }
}
