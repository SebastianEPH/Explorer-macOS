import SwiftUI

/// Fork: lo que abarata cada redibujo de las vistas de archivos (medido: ~100 ms por movimiento del ratón
/// al estirar el recuadro, con 90 archivos). Arreglos sin ajuste: no cambian nada de lo que se ve.

/// El menú del clic derecho se armaba para cada archivo a la vista en cada redibujo. Así solo al abrirlo.
struct DeferredMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// El recuadro de selección. Solo lo observa su dibujo: moverlo no redibuja los archivos.
final class MarqueeBox: ObservableObject {
    @Published var rect: CGRect?
    var contentFrames: [URL: CGRect] = [:]
    var pointer: CGPoint = .zero // no observado: cambia en cada movimiento
    var start: CGPoint = .zero
}

/// Lo que el recuadro va tocando mientras se arrastra. Solo lo observa el fondo de cada archivo: la
/// selección de verdad (barra de estado, menús, barra lateral) se entera al soltar. Cambiarla en cada
/// archivo redibujaba la ventana entera y el recuadro iba a tirones.
final class MarqueeSelection: ObservableObject {
    @Published private(set) var urls: Set<URL>?

    func show(_ next: Set<URL>?) { if next != urls { urls = next } }

    /// Al soltar: lo tocado pasa a ser la selección.
    @MainActor
    func commit(to browser: BrowserModel) {
        if let urls, urls != browser.selection { browser.selection = urls }
        show(nil)
    }

    @MainActor private static let perWindow = NSMapTable<BrowserModel, MarqueeSelection>.weakToStrongObjects()

    @MainActor
    static func of(_ browser: BrowserModel) -> MarqueeSelection {
        if let found = perWindow.object(forKey: browser) { return found }
        let made = MarqueeSelection()
        perWindow.setObject(made, forKey: browser)
        return made
    }
}

/// Fondo de selección de una celda.
struct SelectionFill: View {
    @ObservedObject var marquee: MarqueeSelection
    let url: URL
    let selected: Bool
    let normal: Color

    var body: some View {
        // `normal` ya dice si está seleccionado: cualquier color que no sea transparente ni la preselección.
        SelectedTileShape(selected: marquee.urls?.contains(url) ?? selected,
                          normal: marquee.urls.map { $0.contains(url) ? Color.accentColor.opacity(0.22) : .clear } ?? normal)
    }
}

struct MarqueeRectangle: View {
    @ObservedObject var box: MarqueeBox

    var body: some View {
        if let rect = box.rect {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(nsColor: ListRowHighlight.marqueeColor).opacity(ListRowHighlight.marqueeFill))
                .stroke(Color(nsColor: ListRowHighlight.marqueeColor).opacity(ListRowHighlight.marqueeStroke), lineWidth: 1)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
        }
    }
}
