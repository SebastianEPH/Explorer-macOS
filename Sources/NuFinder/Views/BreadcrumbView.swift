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
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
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
        }
        // La carpeta actual va a la vista (a la derecha), no la primera de la ruta.
        .defaultScrollAnchor(.trailing, for: .initialOffset)
        .defaultScrollAnchor(.trailing, for: .sizeChanges)
        .defaultScrollAnchor(.leading, for: .alignment)
        .onAppear { showCurrent(proxy) }
        .onChange(of: browser.currentURL) { _, _ in showCurrent(proxy) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func showCurrent(_ proxy: ScrollViewProxy) {
        guard let last = components.last else { return }
        DispatchQueue.main.async { proxy.scrollTo(last, anchor: .trailing) }
        // Los botones nuevos se colocan después: se repite cuando ya tienen su ancho.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { proxy.scrollTo(last, anchor: .trailing) }
    }
}
