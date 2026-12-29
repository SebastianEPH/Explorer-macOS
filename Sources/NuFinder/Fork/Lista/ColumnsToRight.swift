import AppKit
import SwiftUI

/// Fork: en la lista, «Nombre» se queda con todo el espacio y Tipo, Tamaño y las fechas van pegadas a la
/// derecha, también al estirar la ventana. `list.columnsToRight`; apagado = reparto del original.
enum ColumnsToRight {
    static let key = "list.columnsToRight"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Fija, con sitio para la fecha más larga en el idioma del Mac.
    static var dateWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        guard isOn else { return (140, 170, nil) }
        let longest = Date(timeIntervalSince1970: 1_796_050_080).formatted(.dateTime.year().month().day().hour().minute()) // 30 nov, 12:08
        let width = ceil((longest as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width) + 16
        return (width, width, width)
    }

    static var sizeWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        let size = SizeColumn.current
        return isOn ? (size.ideal, size.ideal, size.ideal) : size
    }

    static var alignment: Alignment { isOn ? .trailing : .leading }
}

extension View {
    func columnsToRight() -> some View { background(ColumnFiller()) }
}

private struct ColumnFiller: NSViewRepresentable {
    @AppStorage(ColumnsToRight.key) private var on = false

    func makeNSView(context: Context) -> FillerView { FillerView() }
    func updateNSView(_ view: FillerView, context: Context) { view.on = on; view.scheduleFill() }

    final class FillerView: NSView {
        var on = false
        private weak var table: NSTableView?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scheduleFill() }
        override func layout() { super.layout(); scheduleFill() }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        /// La tabla se dibuja después que esta vista y reparte los anchos a su manera: se ajusta después.
        func scheduleFill() {
            for delay in [0.0, 0.15, 0.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.fill() }
            }
        }

        private func fill() {
            guard on, let table = table ?? find(), let clip = table.enclosingScrollView?.contentView,
                  let name = table.tableColumns.first, table.numberOfColumns > 1 else { return }
            table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            // La tabla sigue por debajo de la barra lateral: ese trozo no se ve y no es sitio libre.
            let visible = clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
            let free = visible - table.rect(ofColumn: table.numberOfColumns - 1).maxX - table.rect(ofColumn: 0).minX
            if abs(free) > 1 { name.width = max(name.minWidth, name.width + free) }
            for column in table.tableColumns.dropFirst() { column.headerCell.alignment = .right }
            table.headerView?.needsDisplay = true
        }

        /// La tabla de esta lista: la que ocupa el mismo sitio que esta vista.
        private func find() -> NSTableView? {
            guard let content = window?.contentView else { return nil }
            let mine = convert(bounds, to: nil)
            func search(_ view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(search) }
            let found = search(content).first { table in
                guard let scroll = table.enclosingScrollView, table.numberOfColumns > 1 else { return false }
                return scroll.convert(scroll.bounds, to: nil).intersection(mine).width > mine.width / 2
            }
            guard let found, let clip = found.enclosingScrollView?.contentView else { return nil }
            table = found
            clip.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleFill() }
            })
            return found
        }
    }
}

struct ColumnsToRightSection: View {
    @AppStorage(ColumnsToRight.key) private var on = false

    var body: some View {
        Section("List columns") {
            HStack(spacing: 0) {
                Text("Name").frame(maxWidth: on ? .infinity : 90, alignment: .leading)
                Text("Kind").frame(width: 60, alignment: on ? .trailing : .leading)
                Text("Size").frame(width: 70, alignment: .trailing)
                Text("Date Modified").frame(width: 130, alignment: on ? .trailing : .leading)
                if !on { Spacer() }
            }
            .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            Toggle(isOn: $on) {
                Label("Name takes all the free space", systemImage: "arrow.left.and.right")
                Text("Kind, size and dates stay against the right edge, also when you widen the window.")
            }
        }
    }
}
