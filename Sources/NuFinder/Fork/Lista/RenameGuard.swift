import AppKit
import SwiftUI

/// Fork: «Renombrar» no hacía nada o se quedaba a medias.
/// 1) Al cerrarse el menú contextual macOS devuelve el foco a la lista: el campo se quedaba sin foco.
/// 2) Escribiendo, cualquier cosa que le quitara el foco (recarga de la carpeta, tamaños, otra ventana)
///    dejaba el campo con «E» y sin foco: lo que se escribía después iba a la lista (Intro entraba en
///    la carpeta) y un clic posterior renombraba a «E».
/// Con `rename.keepFocus` (encendido; apagado = original): mientras se renombra, el campo solo pierde
/// el foco por una acción del usuario (clic fuera = terminar como Finder, Esc = cancelar); si se lo
/// quita otra cosa, lo recupera con el cursor al final, sin perder lo escrito.
enum RenameGuard {
    static let grace: TimeInterval = 1.5
    static let keepFocusKey = "rename.keepFocus"

    static var keepsFocus: Bool {
        UserDefaults.standard.object(forKey: keepFocusKey) == nil || UserDefaults.standard.bool(forKey: keepFocusKey)
    }

    static func shouldRefocus(focused: Bool, appearedAt: Date, now: Date = Date(), nameChanged: Bool, stillRenaming: Bool) -> Bool {
        !focused && stillRenaming && !nameChanged && now.timeIntervalSince(appearedAt) <= grace
    }

    /// ¿La pérdida de foco la causó un clic del usuario?
    @MainActor static func lostByClick(_ event: NSEvent? = NSApp.currentEvent) -> Bool {
        guard let type = event?.type else { return false }
        return [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp].contains(type)
    }

    enum Action: Equatable { case none, refocus, commit, cancel }

    /// Qué hacer cuando el campo pierde el foco con `keepFocus` encendido.
    static func onFocusLost(stillRenaming: Bool, byClick: Bool, nameChanged: Bool) -> Action {
        guard stillRenaming else { return .none }
        if byClick { return nameChanged ? .commit : .cancel }
        return .refocus
    }

    /// Recupera el foco con el cursor al final (sin seleccionar todo, que borraría lo escrito al teclear).
    @MainActor static func caretToEnd() {
        DispatchQueue.main.async {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor {
                editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
            }
        }
    }
}

/// Ajustes → Archivos → Iconos y selección → Renombrar.
struct RenameSettingsSection: View {
    @AppStorage(RenameGuard.keepFocusKey) private var keep = true

    var body: some View {
        Section {
            RenameBoxToggle() // Fork: recuadro visible al renombrar
            Toggle(isOn: $keep) {
                Label("Keep the rename field focused", systemImage: "character.cursor.ibeam")
                Text("While renaming, the field only closes when you press Return, Esc or click elsewhere. If something else takes the focus (the folder reloading, another window), it comes back with what you typed. Off: as before, the field can be left half typed and without focus.")
            }
            SettingsPreviewBox(title: "Preview: renaming") {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(.blue)
                    Text(verbatim: keep ? "Explorer|" : "E").padding(.horizontal, 4)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(keep ? Color.accentColor : .gray.opacity(0.4), lineWidth: keep ? 2 : 1))
                    Label(keep ? "Keeps typing until Return" : "Focus lost after the first letter",
                          systemImage: keep ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(keep ? .green : .orange)
                }
            }
        } header: { Text("Rename") }
    }
}
