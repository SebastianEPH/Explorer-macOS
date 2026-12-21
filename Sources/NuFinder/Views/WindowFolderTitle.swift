import AppKit
import SwiftUI

/// Fork: todas las ventanas se llamaban «Explorer», así que la lista de ventanas abiertas del menú
/// Ventana (la pone macOS) decía «Explorer, Explorer…» y no servía. Ahora cada ventana se llama como
/// la carpeta que muestra («Descargas», «Papelera», «AirDrop»), como en el Finder.
/// `windows.titleIsFolder` apagado = «Explorer» (original).
enum WindowFolderTitle {
    static let key = "windows.titleIsFolder"

    static func title(for url: URL, on: Bool) -> String {
        guard on else { return "Explorer" }
        return HomePage.isHome(url) ? HomePage.title(for: url) : FolderDisplayName.name(for: url)
    }
}

struct WindowFolderTitleSync: NSViewRepresentable {
    let url: URL
    @AppStorage(WindowFolderTitle.key) private var on = false

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let title = WindowFolderTitle.title(for: url, on: on)
        DispatchQueue.main.async {
            guard let window = view.window, window.title != title else { return }
            window.title = title
        }
    }
}

struct WindowFolderTitleToggle: View {
    @AppStorage(WindowFolderTitle.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Windows named after their folder", systemImage: "macwindow.on.rectangle")
            Text("The list of open windows at the end of the Window menu shows “Downloads”, “Trash”… instead of “Explorer, Explorer”. Off: every window is called “Explorer”, as before.")
        }
        VStack(alignment: .leading, spacing: 2) {
            Label(on ? String(localized: "Downloads") : "Explorer", systemImage: "checkmark").font(.caption)
            Text(on ? String(localized: "Trash") : "Explorer").font(.caption).padding(.leading, 20)
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
