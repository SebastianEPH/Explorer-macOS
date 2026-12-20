import AppKit
import SwiftUI

/// Fork: al renombrar en la vista de iconos el campo era tan estrecho como el icono, sin borde ni fondo:
/// se veía «8e18d045-40» y nada más. Como Windows: un recuadro blanco/oscuro con borde de color y,
/// en iconos, el nombre entero en varias líneas. `rename.box` apagado = original.
enum RenameBox {
    static let key = "rename.box"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
}

private struct RenameBoxModifier: ViewModifier {
    @AppStorage(RenameBox.key) private var on = false

    func body(content: Content) -> some View {
        if on {
            content
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1.5))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            content
        }
    }
}

extension View {
    func renameBox() -> some View { modifier(RenameBoxModifier()) }
}

struct RenameBoxToggle: View {
    @AppStorage(RenameBox.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Visible box when renaming", systemImage: "character.textbox")
            Text("The name being edited gets a box with a colored border and, in Icons view, the whole name on several lines, like Windows. Off: plain text field as wide as the icon, as before.")
        }
        VStack(spacing: 4) {
            Image(systemName: "doc").font(.title2).foregroundStyle(.secondary)
            Text(on ? "8e18d045-40a1-4c2b-9f3e.mp4" : "8e18d045-40").font(.caption)
                .frame(width: on ? 90 : 70)
                .lineLimit(on ? 3 : 1)
                .multilineTextAlignment(.center)
                .padding(.horizontal, on ? 4 : 0).padding(.vertical, on ? 2 : 0)
                .background(on ? Color(nsColor: .textBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .accessibilityHidden(true)
    }
}
