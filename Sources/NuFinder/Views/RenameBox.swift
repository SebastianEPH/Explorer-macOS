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

/// Fork: al renombrar en la lista, como Windows, el recuadro crece hasta ver el nombre entero y se pone
/// **encima** de las columnas de al lado (Tipo, Tamaño… no se mueven). El campo toma el ancho del texto
/// (`renameOverflow`) y su celda se dibuja por encima de las demás de la fila y sin recortar (`widen`).
/// Al terminar (`renameTarget` = nil; el `onDisappear` de las celdas de `Table` no llega) se deja como estaba.
/// `rename.widen` apagado = original (campo tan ancho como la columna).
@MainActor
enum RenameWiden {
    static let key = "rename.widen"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    private static var raised: [(view: NSView, clips: Bool, z: CGFloat)] = []
    private static var clickMonitor: Any?
    private static weak var editingField: NSTextField?

    /// ¿Un clic en `point` (coordenadas de la ventana) va al recuadro? Incluye su borde (`margin`).
    nonisolated static func clickHitsBox(_ point: NSPoint, box: NSRect, margin: CGFloat = 6) -> Bool {
        box.insetBy(dx: -margin, dy: -margin).contains(point)
    }

    /// Mientras se renombra, los clics dentro del recuadro (también la parte que queda encima de Tipo y
    /// Tamaño, que la tabla se quedaba, y el borde) van al texto: cursor, arrastrar, doble clic.
    private static func startClickRedirect(field: NSTextField) {
        editingField = field
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { handle($0) }
    }

    /// Pasa el clic al campo; se sustituye en pruebas (el campo se queda esperando a que se suelte el botón).
    nonisolated(unsafe) static var forward: @MainActor (NSTextView, NSEvent) -> Void = { $0.mouseDown(with: $1) }

    /// nil = el clic era del recuadro y ya lo recibió el texto.
    static func handle(_ event: NSEvent) -> NSEvent? {
        guard clickMonitor != nil, let field = editingField, let window = field.window, event.window === window,
              let editor = field.currentEditor() as? NSTextView else { return event }
        let box = field.convert(field.bounds, to: nil)
        guard clickHitsBox(event.locationInWindow, box: box) else { return event }
        if let hit = window.contentView?.hitTest(event.locationInWindow), hit === editor || hit.isDescendant(of: editor) { return event }
        forward(editor, event) // el propio campo sigue el arrastre y el doble clic
        return nil
    }

    private static func stopClickRedirect() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        editingField = nil
    }

    /// Ancho del recuadro: el del texto más un margen, sin pasar de `limit`.
    nonisolated static func fieldWidth(textWidth: CGFloat, minimum: CGFloat, limit: CGFloat) -> CGFloat {
        max(minimum, min(textWidth + 24, limit))
    }

    static func fieldWidth(for name: String) -> CGFloat {
        let textWidth = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
        let limit = max(200, (NSApp.keyWindow?.frame.width ?? 900) * 0.7)
        return fieldWidth(textWidth: textWidth, minimum: 120, limit: limit)
    }

    static func widen(name: String, browser: BrowserModel) {
        guard isOn else { return }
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
                    raise(from: field)
                    startClickRedirect(field: field)
                    editor.scrollRangeToVisible(editor.selectedRange())
                }
            }
        }
    }

    /// Desde el campo hasta la fila: sin recortar y la celda del nombre por encima de las otras columnas.
    private static func raise(from field: NSView) {
        guard raised.isEmpty else { return }
        var view: NSView? = field
        while let v = view, !(v is NSTableRowView) {
            raised.append((v, v.clipsToBounds, v.layer?.zPosition ?? 0))
            v.clipsToBounds = false
            if v.superview is NSTableRowView { v.wantsLayer = true; v.layer?.zPosition = 10 }
            view = v.superview
        }
        if let row = view {
            raised.append((row, row.clipsToBounds, row.layer?.zPosition ?? 0))
            row.clipsToBounds = false
        }
    }

    static func restore() {
        stopClickRedirect()
        for entry in raised {
            entry.view.clipsToBounds = entry.clips
            entry.view.layer?.zPosition = entry.z
        }
        raised = []
    }
}

private struct RenameOverflow: ViewModifier {
    let enabled: Bool
    let name: String

    func body(content: Content) -> some View {
        if enabled && RenameWiden.isOn {
            // Ancho propio (crece al escribir); se sale de la celda por la derecha, encima de las demás columnas.
            content.frame(width: RenameWiden.fieldWidth(for: name), alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content
        }
    }
}

/// Fork: un clic fuera del recuadro de renombrar termina el renombrado: guarda si el nombre cambió y, si no,
/// lo cierra. Antes, al pulsar en otra fila o en vacío de la lista, la tabla no le quitaba el foco al campo
/// (a propósito, para no cortar la escritura) y el renombrado seguía abierto. Es un arreglo: sin ajuste.
@MainActor
enum RenameOutsideClick {
    private static var monitor: Any?
    private static weak var browser: BrowserModel?
    private static var url: URL?

    static func watch(_ url: URL, browser: BrowserModel) {
        stop()
        self.url = url
        self.browser = browser
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            handle(event)
            return event
        }
    }

    static func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// El campo que se está editando (en cualquier ventana).
    private static func editingField() -> (NSTextField, NSTextView)? {
        for window in NSApp.windows {
            if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
               let field = editor.delegate as? NSTextField { return (field, editor) }
        }
        return nil
    }

    static func handle(_ event: NSEvent) {
        guard monitor != nil else { return } // ya se atendió (lo llaman su monitor y el de `TableMarquee`)
        guard let browser, let url, browser.renameTarget == url else { stop(); return }
        let editing = editingField()
        if let (field, _) = editing, event.window === field.window,
           RenameWiden.clickHitsBox(event.locationInWindow, box: field.convert(field.bounds, to: nil)) { return }
        let text = editing?.1.string
        stop()
        DispatchQueue.main.async { finish(text: text, url: url, browser: browser) }
    }

    nonisolated static func shouldRename(text: String?, original: String) -> Bool {
        guard let text else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != original
    }

    private static func finish(text: String?, url: URL, browser: BrowserModel) {
        guard browser.renameTarget == url else { return }
        if shouldRename(text: text, original: url.lastPathComponent), let text {
            browser.rename(url, to: text)
        } else {
            browser.renameTarget = nil
        }
    }
}

extension View {
    func renameBox() -> some View { modifier(RenameBoxModifier()) }
    func renameOverflow(_ enabled: Bool, name: String) -> some View { modifier(RenameOverflow(enabled: enabled, name: name)) }
}

struct RenameBoxToggle: View {
    @AppStorage(RenameBox.key) private var on = false
    @AppStorage(RenameWiden.key) private var widen = false

    var body: some View {
        Toggle(isOn: $widen) {
            Label("Rename box grows over the other columns", systemImage: "arrow.left.and.right.text.vertical")
            Text("In the list, the rename box grows to show the whole name and goes over Kind, Size and Date, which stay in place, like Windows. Off: the box is as wide as the Name column, as before.")
        }
        HStack(spacing: 0) { // vista previa: las columnas quedan en su sitio; el recuadro pasa por encima
            Color.clear.frame(width: 130, height: 18)
            Divider().frame(height: 16)
            Text(verbatim: "pkg").font(.caption).foregroundStyle(.secondary).frame(width: 40)
            Divider().frame(height: 16)
            Text(verbatim: "13.5 GB").font(.caption).foregroundStyle(.secondary).frame(width: 60)
        }
        .overlay(alignment: .leading) {
            Text(verbatim: widen ? "Crash.Team.Racing.Nitro.Fueled.pkg" : "Crash.Team.Racing.Ni")
                .font(.caption).lineLimit(1).padding(.horizontal, 4).padding(.vertical, 2)
                .frame(width: widen ? 210 : 126, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1.5))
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
