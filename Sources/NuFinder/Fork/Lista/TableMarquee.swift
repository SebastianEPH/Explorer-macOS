import AppKit
import SwiftUI

/// Fork: recuadro de selección en la vista de lista, como en el Explorador de Windows.
/// Al pulsar en una zona vacía de la lista y arrastrar, se dibuja un recuadro y se seleccionan
/// las filas que toca. También empieza desde el espacio de una fila fuera del nombre.
/// Con ⌘ o ⇧ se añade a la selección; un clic sin arrastrar en vacío la quita.
enum TableMarquee {
    /// Filas que quedan seleccionadas: las que toca el recuadro, más las de antes si se suma.
    static func selection(rows: [Int], base: Set<Int>, additive: Bool) -> Set<Int> {
        additive ? base.union(rows) : Set(rows)
    }

    /// En la columna Nombre, lo que queda a la derecha del icono y el nombre es zona vacía: desde ahí
    /// empieza el recuadro. `x` se mide desde el borde de la columna. Con la zona de clic ancha, todo es nombre.
    static func isBlankBesideName(x: CGFloat, name: String, compact: Bool) -> Bool {
        let text = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
        return compact && x > 41 + ceil(text) + 14 // 41 = margen e icono antes del texto
    }

    /// El recuadro entre dos puntos. Nunca sin ancho ni alto: arrastrando recto hacia abajo quedaba de
    /// ancho 0, macOS decía que no tocaba ninguna fila y la selección se perdía a ratos.
    static func box(from start: CGPoint, to point: CGPoint) -> CGRect {
        CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
               width: max(abs(point.x - start.x), 1), height: max(abs(point.y - start.y), 1))
    }

    /// Donde empieza el icono dentro de la columna Nombre.
    static let iconStart: CGFloat = 10

    /// Margen (pt) junto a los bordes izquierdo, derecho e inferior donde macOS redimensiona la ventana.
    static let resizeMargin: CGFloat = 8

    /// Un clic aquí es para cambiar el tamaño de la ventana: el recuadro no se lo queda.
    /// Antes se lo quedaba si la tabla llegaba a la esquina inferior izquierda: salía el cursor
    /// de redimensionar pero la ventana no cambiaba.
    static func isResizeZone(_ point: NSPoint, windowSize: NSSize, margin: CGFloat = resizeMargin) -> Bool {
        point.x <= margin || point.x >= windowSize.width - margin || point.y <= margin
    }
}

extension View {
    /// `onSelect(filas, sumar)` recibe los índices de fila de la tabla (= `displayedItems`).
    func tableMarquee(onSelect: @escaping (_ rows: Set<Int>) -> Void, current: @escaping () -> Set<Int>,
                      name: @escaping (Int) -> String? = { _ in nil },
                      onOpen: @escaping (Int) -> Void = { _ in },
                      onPress: @escaping () -> Void = {}) -> some View {
        background(TableMarqueeInstaller(onSelect: onSelect, current: current, name: name, onOpen: onOpen, onPress: onPress))
    }
}

struct TableMarqueeInstaller: NSViewRepresentable {
    let onSelect: (Set<Int>) -> Void
    let current: () -> Set<Int>
    var name: (Int) -> String? = { _ in nil }
    var onOpen: (Int) -> Void = { _ in }
    var onPress: () -> Void = {}

    func makeNSView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.onSelect = onSelect
        view.current = current
        view.name = name
        view.onOpen = onOpen
        view.onPress = onPress
        return view
    }

    func updateNSView(_ view: InstallerView, context: Context) {
        view.onSelect = onSelect
        view.current = current
        view.name = name
        view.onOpen = onOpen
        view.onPress = onPress
    }

    final class InstallerView: NSView {
        var onSelect: ((Set<Int>) -> Void)?
        var current: (() -> Set<Int>)?
        var name: ((Int) -> String?)?
        var onOpen: ((Int) -> Void)?
        var onPress: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?
        private weak var table: NSTableView?
        private var start: NSPoint = .zero
        private var base: Set<Int> = []
        private var additive = false
        private var dragging = false
        private var startRow = -1
        private var pending: Set<Int>? // lo que toca el recuadro, aún sin pasar al modelo
        private var overlay: NSView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown, RenameWiden.handle(event) == nil { return nil } // clic en el recuadro de renombrar: va al texto
                if event.type == .leftMouseDown { RenameOutsideClick.handle(event) } // clic fuera: termina el renombrado
                return self.handle(event)
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        func handle(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .leftMouseDown:
                guard event.window === window, !isHiddenOrHasHiddenAncestor,
                      let win = event.window, !(win.styleMask.contains(.resizable)
                          && TableMarquee.isResizeZone(event.locationInWindow, windowSize: win.frame.size)),
                      !event.modifierFlags.contains(.control),
                      convert(bounds, to: nil).contains(event.locationInWindow),
                      let table = tableUnder(event) else { return event }
                let point = table.convert(event.locationInWindow, from: nil)
                // Como en Windows: desde una zona vacía o desde el espacio de una fila fuera del nombre
                // (columnas Tipo, Tamaño, Fecha…). Sobre el nombre se sigue arrastrando el archivo.
                guard table.bounds.contains(point) else { return event }
                let row = table.row(at: point)
                let besideName = row >= 0 && table.column(at: point) == 0 && name?(row).map {
                    TableMarquee.isBlankBesideName(x: point.x - table.rect(ofColumn: 0).minX, name: $0,
                                                   compact: UserDefaults.standard.object(forKey: ItemHitAreaSettings.compactKey) == nil
                                                       || UserDefaults.standard.bool(forKey: ItemHitAreaSettings.compactKey))
                } == true
                // El margen antes del icono también es vacío: si lo coge la tabla, selecciona fila a fila
                // cambiando el modelo y redibuja toda la ventana en cada una.
                let column = table.column(at: point) // -1 en los márgenes de la tabla
                let beforeIcon = table.numberOfColumns > 0 && point.x < table.rect(ofColumn: 0).minX + TableMarquee.iconStart
                guard row == -1 || column != 0 || beforeIcon || besideName else { return event }
                // El clic se queda aquí: sin avisar, el panel dividido no se enteraba de que ahora es el activo
                // y ⌘C, ⌘X y ⌘V actuaban sobre el otro.
                onPress?()
                // Doble clic en una fila fuera del nombre: abrirla. Se hace aquí porque solo el icono y el
                // nombre tienen acción propia; dejarlo pasar a la tabla no abría nada.
                if row >= 0 && event.clickCount >= 2 {
                    if event.clickCount == 2 { onOpen?(row) }
                    return nil
                }
                startRow = row
                self.table = table
                start = point
                additive = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
                base = current?() ?? []
                dragging = false
                pending = nil
                window?.makeFirstResponder(table)
                return nil
            case .leftMouseDragged:
                guard let table else { return event }
                table.autoscroll(with: event)
                let point = table.convert(event.locationInWindow, from: nil)
                if !dragging, hypot(point.x - start.x, point.y - start.y) < 3 { return nil }
                dragging = true
                let rect = TableMarquee.box(from: start, to: point).intersection(table.bounds)
                showOverlay(rect, in: table)
                let range = table.rows(in: rect)
                let rows = range.length > 0 ? Array(range.location..<(range.location + range.length)) : []
                let next = TableMarquee.selection(rows: rows, base: base, additive: additive)
                // Cambiar la selección del modelo redibuja la ventana entera (~100 ms por fila): mientras se
                // arrastra solo se pintan las filas y se aplica al soltar.
                if let painter = table.subviews.lazy.compactMap({ $0 as? RowHighlightView }).first {
                    pending = next
                    painter.preview(next)
                } else {
                    onSelect?(next)
                }
                return nil
            case .leftMouseUp:
                guard table != nil else { return event }
                if !dragging {
                    // Clic sin arrastrar: en una fila la selecciona (⌘/⇧ la suma o la quita); en vacío, deselecciona.
                    if startRow >= 0 {
                        onSelect?(additive ? base.symmetricDifference([startRow]) : [startRow])
                    } else if !additive {
                        onSelect?([])
                    }
                }
                if let pending {
                    onSelect?(pending)
                    // El dibujo vuelve a la selección de verdad cuando el modelo ya la tiene.
                    let painter = table?.subviews.lazy.compactMap({ $0 as? RowHighlightView }).first
                    DispatchQueue.main.async { painter?.preview(nil) }
                }
                pending = nil
                overlay?.removeFromSuperview()
                overlay = nil
                table = nil
                dragging = false
                return nil
            default:
                return event
            }
        }

        private func tableUnder(_ event: NSEvent) -> NSTableView? {
            guard let content = window?.contentView else { return nil }
            var view = content.hitTest(content.convert(event.locationInWindow, from: nil))
            while let current = view {
                if let table = current as? NSTableView { return table }
                if let scroll = current as? NSScrollView, let table = scroll.documentView as? NSTableView { return table }
                if let clip = current as? NSClipView, let table = clip.documentView as? NSTableView { return table }
                view = current.superview
            }
            return nil
        }

        private func showOverlay(_ rect: NSRect, in table: NSTableView) {
            let overlay = self.overlay ?? {
                let view = NSView()
                view.wantsLayer = true
                view.layer?.backgroundColor = ListRowHighlight.marqueeColor.withAlphaComponent(ListRowHighlight.marqueeFill).cgColor
                view.layer?.borderColor = ListRowHighlight.marqueeColor.withAlphaComponent(ListRowHighlight.marqueeStroke).cgColor
                view.layer?.borderWidth = 1
                view.layer?.cornerRadius = 2
                table.addSubview(view)
                self.overlay = view
                return view
            }()
            overlay.frame = rect
        }
    }
}
