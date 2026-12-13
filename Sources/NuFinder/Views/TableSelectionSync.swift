import AppKit
import SwiftUI

/// Fork: una sola selección en la vista de lista.
///
/// En el original la lista pinta dos selecciones: la fila de la `NSTableView` (azul fuerte, toda la
/// fila) y un fondo propio en la celda Nombre (azul claro, `selectionColor`). Cuando la selección
/// cambia sin pasar por la tabla (clic sobre el nombre, que se queda el gesto de arrastre; clic
/// derecho; soltar encima de una carpeta; recuadro), la tabla no se entera y solo se ve el azul claro
/// en el nombre; un segundo clic la marcaba entera. Con `list.syncSelection` (encendido; apagado =
/// original) la tabla marca siempre las mismas filas que `browser.selection`.
enum TableSelectionSync {
    static let key = "list.syncSelection"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key)
    }

    /// Filas que deben verse marcadas para esa selección.
    static func rows(for selection: Set<URL>, in items: [FileItem]) -> IndexSet {
        IndexSet(items.indices.filter { selection.contains(items[$0].url) })
    }

    /// Pone la tabla igual que la selección; devuelve si hizo falta cambiar algo.
    @discardableResult
    static func apply(_ selection: Set<URL>, items: [FileItem], to table: NSTableView) -> Bool {
        let wanted = rows(for: selection, in: items).filteredIndexSet { $0 < table.numberOfRows }
        guard table.selectedRowIndexes != wanted else { return false }
        table.selectRowIndexes(wanted, byExtendingSelection: false)
        return true
    }

    /// Da el foco a la tabla para que la fila se vea en azul fuerte (sin foco macOS la pinta apagada
    /// y solo destacaba el azul claro del nombre). No se lo quita a un campo de texto (renombrar, buscar, ruta).
    static func focus(_ table: NSTableView) {
        guard let window = table.window, window.firstResponder !== table,
              !(window.firstResponder is NSText) else { return }
        window.makeFirstResponder(table)
    }

    /// Espera antes de marcar la fila: tras un clic sencillo, el tiempo de doble clic de macOS.
    static func delay(after event: NSEvent?, interval: TimeInterval = NSEvent.doubleClickInterval) -> TimeInterval {
        guard let event, [.leftMouseDown, .leftMouseUp].contains(event.type), event.clickCount == 1 else { return 0 }
        return interval
    }

    /// La `NSTableView` más cercana a una vista colocada junto a la `Table` de SwiftUI.
    static func table(near view: NSView) -> NSTableView? {
        var current: NSView? = view
        while let node = current {
            if let table = find(in: node) { return table }
            current = node.superview
        }
        return nil
    }

    private static func find(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for sub in view.subviews { if let table = find(in: sub) { return table } }
        return nil
    }
}

extension View {
    /// Mantiene la fila marcada de la tabla igual que la selección del modelo.
    func tableSelectionSync(_ browser: BrowserModel) -> some View {
        background(TableSelectionSyncAnchor(selection: browser.selection, items: browser.displayedItems))
    }
}

private struct TableSelectionSyncAnchor: NSViewRepresentable {
    let selection: Set<URL>
    let items: [FileItem]

    final class Coordinator { var last: Set<URL> = [] }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        guard TableSelectionSync.isEnabled, selection != context.coordinator.last else { return }
        context.coordinator.last = selection
        let selection = selection, items = items
        let coordinator = context.coordinator
        // Tocar la tabla entre los dos clics de un doble clic la redibuja y SwiftUI pierde la cuenta:
        // el segundo clic contaba como primero y hacían falta tres. Tras un clic se espera a que pase
        // el tiempo de doble clic.
        let delay = TableSelectionSync.delay(after: NSApp.currentEvent)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard coordinator.last == selection, let table = TableSelectionSync.table(near: view) else { return }
            TableSelectionSync.apply(selection, items: items, to: table)
            if !selection.isEmpty { TableSelectionSync.focus(table) }
        }
    }
}

/// Ajustes → Archivos → Iconos y selección.
struct TableSelectionSyncSection: View {
    @AppStorage(TableSelectionSync.key) private var sync = true

    var body: some View {
        Section {
            Toggle(isOn: $sync) {
                Label("One selection in the list", systemImage: "list.bullet.rectangle")
                Text("A single click marks the whole row. Off: as before, sometimes only the name gets a light blue background and you have to click again to mark the whole row.")
            }
            SettingsPreviewBox(title: "Preview: selected file in the list") {
                HStack(spacing: 8) {
                    Image(systemName: "doc.fill").foregroundStyle(.secondary)
                    Text(verbatim: "ficha-tecnica.pdf")
                        .padding(.horizontal, 4)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.22)))
                    Spacer()
                    Text(verbatim: "PDF").foregroundStyle(.secondary)
                    Text(verbatim: "2 MB").foregroundStyle(.secondary)
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 5).fill(sync ? Color.accentColor.opacity(0.35) : .clear))
            }
        } header: { Text("Selection") }
    }
}
