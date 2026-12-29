import SwiftUI

/// Fork: en las vistas de iconos, el dibujo de la selección ocupa toda la celda, pero el clic (y arrastrar,
/// clic derecho, rueda y recuadro) solo cuenta sobre el icono y el nombre, con un margen pequeño.
/// Va con «Zona de clic compacta»; apagada = toda la celda, como el original.
enum TightHitArea {
    static let marginKey = "files.hitMargin"
    static let defaultMargin = 4.0
    fileprivate static let space = "tightHit"

    static var margin: Double {
        UserDefaults.standard.object(forKey: marginKey) == nil ? defaultMargin : UserDefaults.standard.double(forKey: marginKey)
    }
}

/// La zona que responde dentro de una celda. Sin piezas medidas (o apagado), la celda entera.
struct HitShape: Shape {
    var parts: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if parts.isEmpty { path.addRect(rect) } else { path.addRects(parts) }
        return path
    }

    func contains(_ point: CGPoint) -> Bool { parts.isEmpty || parts.contains { $0.contains(point) } }
}

private struct HitPartsKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Esta pieza de la celda (icono o nombre) responde al clic.
    func hitPart() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: HitPartsKey.self, value: [geometry.frame(in: .named(TightHitArea.space))])
            }
        }
    }
}

/// Mide las piezas marcadas con `hitPart()` y le da a la celda su zona de clic.
struct HitTile<Content: View>: View {
    let enabled: Bool
    var onParts: ([CGRect]) -> Void = { _ in }
    @ViewBuilder let content: (HitShape) -> Content
    @State private var parts: [CGRect] = []
    @AppStorage(TightHitArea.marginKey) private var margin = TightHitArea.defaultMargin

    var body: some View {
        content(HitShape(parts: enabled ? parts.map { $0.insetBy(dx: -margin, dy: -margin) } : []))
            .coordinateSpace(name: TightHitArea.space)
            .onPreferenceChange(HitPartsKey.self) { found in
                parts = found
                onParts(found)
            }
    }
}
