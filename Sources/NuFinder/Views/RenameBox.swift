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

/// Fork: el campo de renombrar de SwiftUI en la lista no se desplazaba (`isScrollable = false`): con un
/// nombre largo, al ir a la derecha el cursor salía del campo y no se veía el final. Como en Windows,
/// el texto se desplaza para que el cursor siempre se vea. Es un arreglo: sin ajuste.
@MainActor
enum RenameScroll {
    static func makeScrollable() {
        for delay in [0.02, 0.1, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                for window in NSApp.windows {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                          let field = editor.delegate as? NSTextField, let cell = field.cell,
                          !cell.isScrollable, field.maximumNumberOfLines <= 1 else { continue }
                    cell.isScrollable = true
                    cell.wraps = false
                    cell.lineBreakMode = .byClipping
                    editor.isHorizontallyResizable = true
                    editor.textContainer?.widthTracksTextView = false
                    editor.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: editor.textContainer?.containerSize.height ?? 1000)
                    editor.scrollRangeToVisible(editor.selectedRange())
                }
            }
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
