import AppKit
import SwiftUI

/// Fork: macOS pone los avisos (`NSAlert.runModal`) en el tercio de arriba de la pantalla, no en el
/// centro (así lo hace AppKit, también `NSWindow.center()`). Con `alerts.centered` encendido se
/// colocan justo en el centro de la ventana de Explorer de delante (o de la pantalla si no hay),
/// como los diálogos de Windows. Apagado = posición de macOS (original).
enum CenteredAlerts {
    static let key = "alerts.centered"
    /// En las pruebas no hay quien pulse: ningún aviso se muestra ni se queda esperando; se responde el
    /// segundo botón (en las confirmaciones, el de no hacer nada).
    nonisolated static func isUnattended(_ environment: [String: String] = ProcessInfo.processInfo.environment,
                                         program: String = ProcessInfo.processInfo.processName) -> Bool {
        environment["EXPLORER_TESTS"] == "1" || program.hasPrefix("swiftpm-testing") || program.hasPrefix("explorer-pruebas")
    }
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    /// Origen para que `size` quede centrado en `area` (función pura, para pruebas).
    static func origin(for size: NSSize, in area: NSRect) -> NSPoint {
        NSPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded())
    }

    /// Ventana de referencia: la de Explorer de delante; si no, la pantalla visible.
    @MainActor
    static func area(excluding window: NSWindow) -> NSRect {
        if let parent = (NSApp.keyWindow ?? NSApp.mainWindow), parent !== window, parent.isVisible {
            return parent.frame
        }
        return (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
    }

    @MainActor
    static func place(_ window: NSWindow, in area: NSRect) {
        guard area != .zero else { return }
        window.setFrameOrigin(origin(for: window.frame.size, in: area))
    }
}

extension NSAlert {
    /// Como `runModal()`, pero centrado si `alerts.centered` está encendido.
    @MainActor @discardableResult
    func runCentered() -> NSApplication.ModalResponse {
        if CenteredAlerts.isUnattended() { return .alertSecondButtonReturn }
        guard CenteredAlerts.isOn() else { return runModal() }
        let area = CenteredAlerts.area(excluding: window)
        layout()
        CenteredAlerts.place(window, in: area)
        // `runModal` vuelve a colocarla arriba: se corrige en cuanto empieza el bucle modal.
        RunLoop.main.perform(inModes: [.modalPanel, .common]) { [window] in
            MainActor.assumeIsolated { CenteredAlerts.place(window, in: area) }
        }
        return runModal()
    }
}

/// Ajustes → General: interruptor con vista previa.
struct CenteredAlertsToggle: View {
    @AppStorage(CenteredAlerts.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Center confirmation windows", systemImage: "rectangle.center.inset.filled")
            Text("Warnings and confirmations (delete, empty Trash, replace…) appear in the middle of the Explorer window. Off: near the top of the screen, as macOS does.")
        }
        ZStack(alignment: on ? .center : .top) {
            RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4))
            RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.35))
                .frame(width: 70, height: 26)
                .padding(.top, on ? 0 : 6)
        }
        .frame(width: 180, height: 90)
        .accessibilityHidden(true)
    }
}
