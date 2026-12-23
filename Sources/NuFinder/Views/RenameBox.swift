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

/// Fork: al renombrar en la lista, como Windows, el campo se ensancha para ver el nombre entero:
/// la columna Nombre crece lo que haga falta (sin pasar del ancho visible de la tabla) y al terminar
/// vuelve a su ancho (se vigila `renameTarget`: el `onDisappear` de las celdas de la tabla no llega).
/// `rename.widen` apagado = original.
@MainActor
enum RenameWiden {
    static let key = "rename.widen"
    private static weak var column: NSTableColumn?
    private static var originalWidth: CGFloat?

    /// Ancho que necesita el nombre: texto + icono y márgenes, sin pasar de lo visible.
    nonisolated static func targetWidth(textWidth: CGFloat, current: CGFloat, visible: CGFloat) -> CGFloat {
        let wanted = textWidth + 70
        return max(current, min(wanted, visible - 120))
    }

    static func widen(name: String, browser: BrowserModel) {
        guard UserDefaults.standard.bool(forKey: key) else { return }
        // Al terminar de renombrar (Intro, Esc, clic) la columna vuelve a su ancho.
        Task { @MainActor [weak browser] in
            try? await Task.sleep(for: .milliseconds(300))
            while let browser, browser.renameTarget != nil { try? await Task.sleep(for: .milliseconds(150)) }
            restore()
        }
        for delay in [0.05, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                for window in NSApp.windows {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                          let field = editor.delegate as? NSTextField else { continue }
                    var view: NSView? = field
                    while let v = view, !(v is NSTableView) { view = v.superview }
                    guard let table = view as? NSTableView, let first = table.tableColumns.first else { continue }
                    let font = field.font ?? .systemFont(ofSize: NSFont.systemFontSize)
                    let text = (editor.string.isEmpty ? name : editor.string) as NSString
                    let textWidth = text.size(withAttributes: [.font: font]).width
                    let visible = table.enclosingScrollView?.contentView.bounds.width ?? table.bounds.width
                    let target = targetWidth(textWidth: textWidth, current: first.width, visible: visible)
                    guard target > first.width + 1 else { continue }
                    if column !== first { column = first; originalWidth = first.width }
                    first.width = target
                    editor.scrollRangeToVisible(editor.selectedRange())
                }
            }
        }
    }

    static func restore() {
        guard let column, let originalWidth else { return }
        column.width = originalWidth
        Self.column = nil
        Self.originalWidth = nil
    }
}

extension View {
    func renameBox() -> some View { modifier(RenameBoxModifier()) }
}

struct RenameBoxToggle: View {
    @AppStorage(RenameBox.key) private var on = false
    @AppStorage(RenameWiden.key) private var widen = false

    var body: some View {
        Toggle(isOn: $widen) {
            Label("Widen the Name column while renaming", systemImage: "arrow.left.and.right.text.vertical")
            Text("In the list, the Name column grows to show the whole name while you rename, and goes back to its width when you finish, like Windows. Off: the field stays as wide as the column, as before.")
        }
        HStack(spacing: 0) { // vista previa
            Text(verbatim: widen ? "Crash.Team.Racing.Nitro.Fueled.pkg" : "Crash.Team.Racing.Ni")
                .font(.caption).padding(.horizontal, 4).padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1.5))
                .frame(width: widen ? 220 : 130, alignment: .leading)
            Divider().frame(height: 16)
            Text(verbatim: "pkg").font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
        }
        .accessibilityHidden(true)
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
