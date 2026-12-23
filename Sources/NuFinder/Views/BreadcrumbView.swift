import SwiftUI

struct BreadcrumbView: View {
    @EnvironmentObject private var browser: BrowserModel

    private var components: [URL] {
        Self.componentURLs(for: browser.currentURL)
    }

    static func componentURLs(for url: URL) -> [URL] {
        if HomePage.isHome(url) { return [url] } // Fork
        let names = url.standardizedFileURL.pathComponents
        var result: [URL] = []
        var path = "/"
        result.append(URL(fileURLWithPath: path, isDirectory: true))
        for name in names.dropFirst() {
            path = (path as NSString).appendingPathComponent(name)
            result.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        return result
    }

    var body: some View {
        // Fork: sin ScrollView (el desplazamiento dejaba tapado el final del nombre de la carpeta actual).
        // Alineada a la izquierda; si no cabe, se ve el final y se corta por la izquierda (`TrailingPathLayout`).
        TrailingPathLayout(spacing: 3) {
                ForEach(Array(components.enumerated()), id: \.element) { index, url in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        browser.navigate(to: url)
                    } label: {
                        Label(
                            HomePage.isHome(url) ? HomePage.title(for: url) : url.path == "/" ? "Macintosh HD" : FolderDisplayName.name(for: url),
                            systemImage: HomePage.isHome(url) ? HomePage.symbol(for: url) : index == components.count - 1 ? "folder.fill" : "folder"
                        )
                        .lineLimit(1)
                    }
                    .buttonStyle(HoverPressButtonStyle()) // Fork: efecto al pasar el ratón y al pulsar
                    .windowsDropTarget(url, browser: browser) // Fork: soltar archivos en la ruta, como Windows
                    .contextMenu {
                        Button("Open in New Tab") { browser.newTab(at: url) }
                        Button("Open in New Window") { WindowService.open(at: url) }
                    }
                    .id(url)
                }
        }
        .clipped()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Fork: coloca los elementos desde el borde derecho; los primeros que no caben quedan fuera (se recortan).
/// La carpeta actual siempre se ve entera.
struct TrailingPathLayout: Layout {
    var spacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let total = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
        let height = sizes.map(\.height).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, total) } ?? total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let total = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, sizes.count - 1))
        // Si cabe, alineada a la izquierda; si no, desde la derecha (se oculta el principio de la ruta).
        var x = Self.startsAtLeft(total: total, available: bounds.width) ? bounds.minX + total : bounds.maxX
        for subview in subviews.reversed() {
            let size = subview.sizeThatFits(.unspecified)
            x -= size.width
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x -= spacing
        }
    }

    nonisolated static func startsAtLeft(total: CGFloat, available: CGFloat) -> Bool { total <= available }

    /// Qué elementos se ven enteros (para pruebas): índices desde el final que caben en `width`.
    static func visibleCount(widths: [CGFloat], spacing: CGFloat, in width: CGFloat) -> Int {
        var used: CGFloat = 0
        var count = 0
        for w in widths.reversed() {
            let next = used + w + (count > 0 ? spacing : 0)
            if next > width { break }
            used = next; count += 1
        }
        return count
    }
}
