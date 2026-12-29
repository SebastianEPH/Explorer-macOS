import AppKit

/// Fork: un clic fuera de un campo de texto le quita el cursor (buscador, ruta).
/// Los iconos nunca toman el foco del teclado: tras usar el buscador una vez, se quedaba con él
/// aunque se pulsaran archivos, y las letras buscaban, y Suprimir y las flechas no actuaban.
@MainActor
enum SearchFocusRelease {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            handle(event)
            return event
        }
    }

    static func handle(_ event: NSEvent) {
        guard let window = event.window, window.attachedSheet == nil,
              KeyWindowFocus.shared.isBrowserWindow(window),
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              KeyWindowFocus.shared.browser(for: window)?.renameTarget == nil, // renombrar tiene su propio control
              let frame = window.contentView?.superview else { return }
        var view = frame.hitTest(event.locationInWindow)
        while let current = view {
            if current is NSTextField || current is NSTextView { return } // dentro de un campo de texto
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }
}
