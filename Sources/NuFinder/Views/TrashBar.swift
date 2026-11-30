import AppKit
import SwiftUI

/// Fork: en la Papelera no había nada que dijera dónde estabas ni cómo vaciarla.
/// Barra encima de la lista (solo dentro de una papelera): «Papelera · N elementos» y «Vaciar Papelera».
/// `trash.showBar` (apagado = original; encendido en `DefaultSettings.mine`).
enum TrashBar {
    static let key = "trash.showBar"

    /// ¿Es la carpeta de una papelera (la propia, no algo de dentro)?
    static func isTrashFolder(_ url: URL, roots: [URL] = TrashDelete.trashRoots()) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return roots.contains { $0.standardizedFileURL.resolvingSymlinksInPath().path == path }
    }

    /// Borra todo lo que hay dentro de `folder` (tras confirmar). Devuelve el error, si lo hay.
    nonisolated(unsafe) static var confirm: @MainActor (Int) -> Bool = { count in
        let alert = NSAlert()
        alert.messageText = String(localized: "Empty the Trash?")
        alert.informativeText = String(localized: "The items will be deleted permanently. This can’t be undone.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Empty Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    static func empty(_ folder: URL, count: Int) -> String? {
        guard confirm(count) else { return nil }
        do {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
            return nil
        } catch {
            return String(localized: "Couldn’t empty the Trash: \(error.localizedDescription). Explorer may need Full Disk Access (Settings → System).")
        }
    }
}

struct TrashBarView: View {
    @EnvironmentObject private var browser: BrowserModel
    @AppStorage(TrashBar.key) private var on = false

    var body: some View {
        if on, TrashBar.isTrashFolder(browser.currentURL) {
            let count = browser.items.filter { $0.name != ".DS_Store" }.count
            VStack(spacing: 0) {
                TrashBarContent(count: count) {
                    if let error = TrashBar.empty(browser.currentURL, count: count) { browser.errorMessage = error }
                    browser.reload()
                }
                Divider()
            }
        }
    }
}

struct TrashBarContent: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: count == 0 ? "trash" : "trash.fill").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Trash").font(.headline)
                Text(count == 0 ? "The Trash is empty" : "\(count) items · emptying deletes them permanently")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Empty Trash", role: .destructive, action: action)
                .disabled(count == 0)
                .help(count == 0 ? Text("Nothing to delete") : Text("Delete everything in the Trash permanently"))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.bar)
    }
}

struct TrashBarToggle: View {
    @AppStorage(TrashBar.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Trash bar with “Empty Trash”", systemImage: "trash")
            Text("Inside the Trash, a bar on top says how many items there are and has an “Empty Trash” button. Off: the Trash looks like any other folder, as before.")
        }
        SettingsPreviewBox(title: "Preview: inside the Trash") {
            if on { TrashBarContent(count: 3) {} } else {
                Text("No bar").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
