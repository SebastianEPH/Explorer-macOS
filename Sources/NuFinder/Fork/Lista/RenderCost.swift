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
}

struct MarqueeRectangle: View {
    @ObservedObject var box: MarqueeBox

    var body: some View {
        if let rect = box.rect {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color.accentColor.opacity(0.12))
                .stroke(Color.accentColor.opacity(0.75), lineWidth: 1)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
        }
    }
}
