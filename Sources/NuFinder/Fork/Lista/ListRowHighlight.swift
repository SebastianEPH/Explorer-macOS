import AppKit
import SwiftUI

/// Fork: como el Explorador de Windows, en todas las vistas: al pasar el ratón se marca en gris
/// (preselección) y lo seleccionado lleva el mismo gris con un contorno. `list.grayOutline`;
/// apagado = el azul de siempre. `list.outlineColor` = "gray" o "accent".
enum ListRowHighlight {
    static let key = "list.grayOutline"
    static let colorKey = "list.outlineColor"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    /// Un solo gris, sólido: con transparencia salía distinto según lo de debajo (las rayas de la lista).
    static let fill = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.2 : 0.915, alpha: 1)
    }
    static let strengthKey = "list.outlineOpacity"
    static let defaultStrength = 0.3
    static var strength: Double { UserDefaults.standard.object(forKey: strengthKey) as? Double ?? defaultStrength }
    /// Color de la preselección: el mismo en lista, iconos y compacta.
    static var hover: Color { isOn ? Color(nsColor: fill) : Color.accentColor.opacity(0.08) }
    /// Color del recuadro que se estira.
    static var marqueeColor: NSColor { isOn ? .labelColor : .controlAccentColor }
    static let marqueeKey = "list.marqueeOpacity"
    /// Oscuridad del relleno del recuadro que se estira; el borde va con el doble y medio.
    static var marqueeFill: Double {
        UserDefaults.standard.object(forKey: marqueeKey) as? Double ?? (isOn ? 0.2 : 0.14)
    }
    static var marqueeStroke: Double { min(marqueeFill * 2.5 + 0.1, 0.9) }
    static var outline: NSColor {
        UserDefaults.standard.string(forKey: colorKey) == "accent" ? .controlAccentColor : NSColor.labelColor.withAlphaComponent(strength)
    }
}

/// Fondo de un archivo en iconos y compacta: el mismo gris y contorno que una fila de la lista.
struct SelectedTileShape: View {
    let selected: Bool
    let normal: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        if ListRowHighlight.isOn && selected {
            shape.fill(Color(nsColor: ListRowHighlight.fill))
                .overlay { shape.strokeBorder(Color(nsColor: ListRowHighlight.outline)) }
        } else {
            shape.fill(normal)
        }
    }
}

extension View {
    func listRowHighlight(isSelected: @escaping (Int) -> Bool) -> some View {
        background(RowHighlightInstaller(isSelected: isSelected))
    }
}

private struct RowHighlightInstaller: NSViewRepresentable {
    let isSelected: (Int) -> Bool
    @AppStorage(ListRowHighlight.key) private var on = false
    @AppStorage(ListRowHighlight.colorKey) private var color = "gray"

    func makeNSView(context: Context) -> Finder { Finder() }

    func updateNSView(_ view: Finder, context: Context) {
        view.isSelected = isSelected
        view.on = on
        view.refresh()
    }

    /// Busca la tabla que ocupa el mismo sitio y le pone encima el dibujo de las filas.
    final class Finder: NSView {
        var on = false
        var isSelected: (Int) -> Bool = { _ in false }
        private weak var overlay: RowHighlightView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }

        func refresh() {
            for delay in [0.0, 0.15, 0.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.apply() }
            }
        }

        private func apply() {
            guard let table = overlay?.table ?? find() else { return }
            table.selectionHighlightStyle = on ? .none : .regular
            if on, overlay?.table !== table {
                let view = RowHighlightView(table: table)
                table.addSubview(view)
                overlay = view
            }
            if !on { overlay?.clear(); overlay?.removeFromSuperview(); overlay = nil; return }
            overlay?.isSelected = isSelected
            overlay?.frame = table.bounds
            overlay?.paint()
        }

        private func find() -> NSTableView? {
            guard let content = window?.contentView else { return nil }
            let mine = convert(bounds, to: nil)
            func search(_ view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(search) }
            return search(content).first { table in
                guard let scroll = table.enclosingScrollView, table.numberOfColumns > 1 else { return false }
                return scroll.convert(scroll.bounds, to: nil).intersection(mine).width > mine.width / 2
            }
        }
    }
}

/// Sigue al ratón y al desplazamiento y pone el fondo de cada fila. No dibuja nada encima: antes
/// pintaba sobre las filas y oscurecía el icono y el nombre, como si estuvieran cortados.
final class RowHighlightView: NSView {
    weak var table: NSTableView?
    var isSelected: (Int) -> Bool = { _ in false }
    private(set) var previewRows: Set<Int>? // recuadro en marcha: manda sobre la selección

    func preview(_ rows: Set<Int>?) {
        previewRows = rows
        paint()
    }
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init(table: NSTableView) {
        self.table = table
        super.init(frame: table.bounds)
        autoresizingMask = [.width, .height]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        if let clip = table.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.paint() }
                DispatchQueue.main.async { self?.paint() } // las filas nuevas aparecen después
            }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseMoved(with event: NSEvent) { paint() }
    override func mouseEntered(with event: NSEvent) { paint() }
    override func mouseExited(with event: NSEvent) { paint() }

    private var hoveredRow: Int {
        guard let table, let window else { return -1 }
        let point = table.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return table.visibleRect.contains(point) ? table.row(at: point) : -1
    }

    func paint() {
        let hovered = hoveredRow
        table?.enumerateAvailableRowViews { rowView, row in
            let selected = self.previewRows?.contains(row) ?? self.isSelected(row)
            let found = rowView.subviews.lazy.compactMap { $0 as? RowFill }.first
            guard selected || row == hovered else { found?.isHidden = true; return }
            let fill = found ?? RowFill(frame: .zero)
            if found == nil { rowView.addSubview(fill, positioned: .below, relativeTo: nil) }
            fill.frame = rowView.bounds.insetBy(dx: 8, dy: 1)
            fill.autoresizingMask = [.width, .height]
            fill.outlined = selected
            fill.isHidden = false
            fill.needsDisplay = true
        }
    }

    func clear() {
        table?.enumerateAvailableRowViews { rowView, _ in
            rowView.subviews.filter { $0 is RowFill }.forEach { $0.removeFromSuperview() }
        }
    }
}

/// Fondo gris de una fila, detrás de sus celdas.
final class RowFill: NSView {
    var outlined = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        ListRowHighlight.fill.setFill()
        path.fill()
        if outlined {
            ListRowHighlight.outline.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

struct ListRowHighlightSection: View {
    @AppStorage(ListRowHighlight.key) private var on = false
    @AppStorage(ListRowHighlight.colorKey) private var color = "gray"
    @AppStorage(ListRowHighlight.strengthKey) private var strength = ListRowHighlight.defaultStrength
    @AppStorage(ListRowHighlight.marqueeKey) private var marquee = 0.2

    var body: some View {
        Section("Selection color") {
            VStack(spacing: 4) { // vista previa: normal, ratón encima, seleccionada
                ForEach(0..<3, id: \.self) { row in
                    HStack { Image(systemName: "folder.fill"); Text(verbatim: ["Roms", "vms", "ISOS"][row]); Spacer() }
                        .font(.caption)
                        .padding(5)
                        .background(row == 0 ? Color.clear : on ? Color(nsColor: ListRowHighlight.fill) : Color.accentColor.opacity(row == 2 ? 0.8 : 0.08),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            if on && row == 2 { RoundedRectangle(cornerRadius: 6).strokeBorder(color == "accent" ? Color.accentColor : Color.primary.opacity(strength)) }
                        }
                }
            }
            .accessibilityHidden(true)
            Toggle(isOn: $on) {
                Label("Gray highlight and outline, like Windows", systemImage: "rectangle.dashed")
                Text("In every view: hovering marks in gray; what is selected keeps the gray and adds an outline.")
            }
            if on {
                Picker("Outline color", selection: $color) {
                    Text("Gray outline").tag("gray")
                    Text("Accent color outline").tag("accent")
                }
                if color == "gray" {
                    Slider(value: $strength, in: 0.15...0.7) { Text("Outline intensity") }
                }
                Slider(value: $marquee, in: 0.08...0.4) { Text("Selection box darkness") }
            }
        }
    }
}
