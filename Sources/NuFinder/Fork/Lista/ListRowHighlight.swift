import AppKit
import SwiftUI

/// Fork: como el Explorador de Windows, en todas las vistas: al pasar el ratón se marca en gris
/// (preselección) y lo seleccionado lleva el mismo gris con un contorno. `list.grayOutline`;
/// apagado = el azul de siempre. `list.outlineColor` = "gray" o "accent".
enum ListRowHighlight {
    static let key = "list.grayOutline"
    static let colorKey = "list.outlineColor"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    static let fillOpacity = 0.09
    /// Color de la preselección: el mismo en lista, iconos y compacta.
    static var hover: Color { isOn ? Color.primary.opacity(fillOpacity) : Color.accentColor.opacity(0.08) }
    /// Color del recuadro que se estira.
    static var marqueeColor: NSColor { isOn ? .secondaryLabelColor : .controlAccentColor }
    static var outline: NSColor {
        UserDefaults.standard.string(forKey: colorKey) == "accent" ? .controlAccentColor : NSColor.labelColor.withAlphaComponent(0.45)
    }
}

/// Icono y nombre de lo seleccionado, apagados (menos brillo y color), para que se note seleccionado.
/// `list.dimSelected` y `list.dimAmount`; apagado = se ven como siempre.
enum SelectionDim {
    static let key = "list.dimSelected"
    static let amountKey = "list.dimAmount"
    static let defaultAmount = 0.3

    static func amount(selected: Bool, on: Bool, strength: Double) -> Double {
        on && selected ? min(max(strength, 0.1), 0.6) : 0
    }
}

private struct SelectionDimModifier: ViewModifier {
    @ObservedObject var marquee: MarqueeSelection // en iconos la selección se ve mientras se estira
    let url: URL
    let selected: Bool
    @AppStorage(SelectionDim.key) private var on = false
    @AppStorage(SelectionDim.amountKey) private var strength = SelectionDim.defaultAmount

    func body(content: Content) -> some View {
        let dim = SelectionDim.amount(selected: marquee.urls?.contains(url) ?? selected, on: on, strength: strength)
        content.saturation(1 - dim).brightness(-dim * 0.5).opacity(1 - dim * 0.5)
    }
}

extension View {
    @MainActor
    func selectionDim(_ browser: BrowserModel, _ url: URL) -> some View {
        modifier(SelectionDimModifier(marquee: MarqueeSelection.of(browser), url: url, selected: browser.selection.contains(url)))
    }
}

/// Fondo de un archivo en iconos y compacta: el mismo gris y contorno que una fila de la lista.
struct SelectedTileShape: View {
    let selected: Bool
    let normal: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        if ListRowHighlight.isOn && selected {
            shape.fill(Color.primary.opacity(ListRowHighlight.fillOpacity))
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
            if !on { overlay?.removeFromSuperview(); overlay = nil; return }
            overlay?.isSelected = isSelected
            overlay?.frame = table.bounds
            overlay?.needsDisplay = true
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

/// Dibuja la preselección y la selección sobre las filas. No recibe clics.
final class RowHighlightView: NSView {
    weak var table: NSTableView?
    var isSelected: (Int) -> Bool = { _ in false }
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init(table: NSTableView) {
        self.table = table
        super.init(frame: table.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.zPosition = 1
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        if let clip = table.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsDisplay = true }
            }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseMoved(with event: NSEvent) { needsDisplay = true }
    override func mouseEntered(with event: NSEvent) { needsDisplay = true }
    override func mouseExited(with event: NSEvent) { needsDisplay = true }

    private var hoveredRow: Int {
        guard let table, let window else { return -1 }
        let point = table.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return table.visibleRect.contains(point) ? table.row(at: point) : -1
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let table else { return }
        let range = table.rows(in: table.visibleRect)
        let hovered = hoveredRow
        for row in range.location..<(range.location + range.length) {
            let selected = isSelected(row)
            guard selected || row == hovered else { continue }
            let rect = convert(table.rect(ofRow: row), from: table).insetBy(dx: 8, dy: 1)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            NSColor.labelColor.withAlphaComponent(ListRowHighlight.fillOpacity).setFill()
            path.fill()
            if selected {
                ListRowHighlight.outline.setStroke()
                path.lineWidth = 1
                path.stroke()
            }
        }
    }
}

struct ListRowHighlightSection: View {
    @AppStorage(ListRowHighlight.key) private var on = false
    @AppStorage(ListRowHighlight.colorKey) private var color = "gray"
    @AppStorage(SelectionDim.key) private var dims = false
    @AppStorage(SelectionDim.amountKey) private var strength = SelectionDim.defaultAmount

    var body: some View {
        Section("Selection color") {
            VStack(spacing: 4) { // vista previa: normal, ratón encima, seleccionada
                ForEach(0..<3, id: \.self) { row in
                    HStack { Image(systemName: "folder.fill").foregroundStyle(.blue); Text(verbatim: ["Roms", "vms", "ISOS"][row]); Spacer() }
                        .saturation(1 - SelectionDim.amount(selected: row == 2, on: dims, strength: strength))
                        .opacity(1 - SelectionDim.amount(selected: row == 2, on: dims, strength: strength) * 0.5)
                        .font(.caption)
                        .padding(5)
                        .background(row == 0 ? Color.clear : on ? Color.primary.opacity(0.09) : Color.accentColor.opacity(row == 2 ? 0.8 : 0.08),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            if on && row == 2 { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: color == "accent" ? .controlAccentColor : .secondaryLabelColor)) }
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
            }
            Toggle(isOn: $dims) {
                Label("Dim what is selected", systemImage: "circle.lefthalf.filled")
                Text("The icon and name of selected files look muted.")
            }
            if dims {
                Slider(value: $strength, in: 0.1...0.6) { Text("Dim strength") }
            }
        }
    }
}
