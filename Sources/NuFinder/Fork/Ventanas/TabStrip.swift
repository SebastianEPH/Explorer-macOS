import SwiftUI

/// Fork: pestañas que no caben en la barra. Antes la tira se dibujaba siempre a su tamaño completo y la barra la
/// cortaba: la última quedaba pegada al borde, sin margen, sin su X y sin el «+». Ahora, como en Windows 11, los
/// nombres largos se acortan («…») para que quepan todas; si ni así caben, la tira se desplaza y la activa se ve entera.
enum TabStripFit {
    /// Ancho mínimo de una pestaña acortada: icono, unas letras y la X.
    nonisolated static let minimum: CGFloat = 90
    /// Margen a cada lado de la tira (el que pone `TabBarView`).
    nonisolated static let margin: CGFloat = 8

    /// Ancho de cada pestaña para que juntas ocupen `available`: se acortan solo las más anchas, todas al mismo ancho.
    nonisolated static func widths(ideal: [CGFloat], available: CGFloat) -> [CGFloat] {
        var left = available, cap = CGFloat.infinity
        for (index, width) in ideal.sorted().enumerated() {
            let share = left / CGFloat(ideal.count - index)
            if width > share { cap = max(minimum, share.rounded(.down)); break }
            left -= width
        }
        return ideal.map { min($0, cap) }
    }
}

extension EnvironmentValues {
    /// Hueco para las pestañas. Sin él, cada una con su ancho, como en el original.
    @Entry var tabStripWidth: CGFloat?
}

/// La fila de pestañas de `TabBarView`, en lugar de su `HStack(spacing: 3)`.
struct TabStrip<Content: View>: View {
    @Environment(\.tabStripWidth) private var width
    @ViewBuilder let content: Content

    var body: some View {
        TabStripLayout(available: width.map { $0 - TabStripFit.margin * 2 } ?? .infinity) { content }
    }
}

private struct TabStripLayout: Layout {
    let available: CGFloat
    private let spacing: CGFloat = 3

    private func widths(_ subviews: Subviews) -> [CGFloat] {
        TabStripFit.widths(ideal: subviews.map { $0.sizeThatFits(.unspecified).width },
                           available: available - spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: widths(subviews).reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1)),
               height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(subviews)) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }
}

/// Tan ancha como su contenido, sin pasar de `limit` (`fixedSize` no tenía tope y `frame(maxWidth:)` se estira).
private struct HugWidth: Layout {
    let limit: CGFloat

    private func size(_ subviews: Subviews, height: CGFloat?) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let width = min(limit, view.sizeThatFits(ProposedViewSize(width: nil, height: height)).width)
        return CGSize(width: width, height: view.sizeThatFits(ProposedViewSize(width: width, height: height)).height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        size(subviews, height: proposal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Desplaza la tira lo justo para que la pestaña activa se vea entera, con el mismo margen a los dos lados.
private struct ActiveTabVisible: ViewModifier {
    let active: UUID
    @Environment(\.tabStripWidth) private var width

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .contentMargins(.horizontal, TabStripFit.margin, for: .scrollContent)
                .onChange(of: active, initial: true) { _, _ in show(proxy) }
                .onChange(of: width) { _, _ in show(proxy) }
        }
    }

    private func show(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo(active) } // una pestaña recién abierta aún no está colocada
    }
}

/// Las pestañas en su propia barra, bajo la de arriba: el hueco es el ancho de la ventana.
private struct FollowsOwnWidth: ViewModifier {
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.tabStripWidth, width)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

extension View {
    /// La tira ocupa lo que necesita, sin pasar de `limit`.
    func tabStrip(limit: CGFloat) -> some View {
        HugWidth(limit: limit) { environment(\.tabStripWidth, limit) }
    }
    func tabStripFollowsWidth() -> some View { modifier(FollowsOwnWidth()) }
    func activeTabVisible(_ id: UUID) -> some View { modifier(ActiveTabVisible(active: id)) }
}
