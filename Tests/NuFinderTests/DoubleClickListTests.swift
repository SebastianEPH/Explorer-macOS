import AppKit
import Testing
@testable import NuFinder

/// Doble clic en la lista: la fila no se toca entre los dos clics.
@MainActor
struct DoubleClickListTests {
    private func mouse(_ type: NSEvent.EventType, clicks: Int) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                           context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
    }

    @Test func waitsForTheDoubleClickAfterASingleClick() {
        #expect(TableSelectionSync.delay(after: mouse(.leftMouseUp, clicks: 1), interval: 0.5) == 0.5)
        #expect(TableSelectionSync.delay(after: mouse(.leftMouseDown, clicks: 1), interval: 0.5) == 0.5)
        #expect(TableSelectionSync.delay(after: mouse(.leftMouseUp, clicks: 2), interval: 0.5) == 0, "doble clic: ya abre")
        #expect(TableSelectionSync.delay(after: nil, interval: 0.5) == 0, "teclado, recuadro…: al instante")
    }
}
