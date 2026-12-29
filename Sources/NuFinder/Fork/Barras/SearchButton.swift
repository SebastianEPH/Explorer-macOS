import AppKit
import SwiftUI

/// Fork: lupa en la barra de arriba. La búsqueda se abre solo en la pestaña donde se pulsa; las demás
/// siguen sin barra. `toolbar.showsSearchButton`; apagado = la barra fija de siempre.
enum SearchButton {
    static let key = "toolbar.showsSearchButton"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    @MainActor static func isOpen(in browser: BrowserModel) -> Bool { browser.searchOpenTabs.contains(browser.activeTabID) }

    @MainActor
    static func setOpen(_ open: Bool, in browser: BrowserModel) {
        if open {
            browser.searchOpenTabs.insert(browser.activeTabID)
            // La barra recién creada necesita aparecer antes de recibir el foco.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { browser.searchFocusToken = UUID() }
        } else {
            browser.searchOpenTabs.remove(browser.activeTabID)
            if !browser.searchText.isEmpty { browser.searchText = ""; browser.updateSearch() }
        }
    }
}

struct SearchToolbarButton: View {
    @AppStorage(SearchButton.key) private var shows = false
    @ObservedObject var browser: BrowserModel

    var body: some View {
        if shows && !HomePage.isHome(browser.currentURL) {
            let open = SearchButton.isOpen(in: browser)
            Button { SearchButton.setOpen(!open, in: browser) } label: {
                FreeloaderToolbarIcon(systemName: "magnifyingglass", isActive: open)
                    .toolbarTip(open ? String(localized: "Close search") : String(localized: "Search in this tab"))
            }
            .buttonStyle(.plain)
        }
    }
}

/// Texto al pasar el ratón, con el aviso nativo de macOS (no intercepta clics).
private struct NativeTip: NSViewRepresentable {
    let text: String

    final class TipView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> TipView { let view = TipView(); view.toolTip = text; return view }
    func updateNSView(_ view: TipView, context: Context) { view.toolTip = text }
}

extension View {
    /// Para los botones de la barra de arriba: di qué es cada icono.
    func toolbarTip(_ text: String) -> some View { help(text).overlay(NativeTip(text: text)) }
}

/// Icono del botón de Terminal: el de la app elegida (iTerm, Terminal…), que se reconoce solo.
enum TerminalButtonIcon {
    static let key = "toolbar.terminalAppIcon"

    static var appIcon: NSImage? {
        guard UserDefaults.standard.bool(forKey: key) else { return nil }
        let chosen = UserDefaults.standard.string(forKey: "preferredTerminalPath") ?? ""
        let path = FileManager.default.fileExists(atPath: chosen) ? chosen : "/System/Applications/Utilities/Terminal.app"
        return NSWorkspace.shared.icon(forFile: path)
    }
}

struct TerminalToolbarIcon: View {
    @AppStorage(TerminalButtonIcon.key) private var useApp = false

    var body: some View {
        if useApp, let icon = TerminalButtonIcon.appIcon {
            Image(nsImage: icon).resizable().frame(width: 22, height: 22).frame(width: 30, height: 26).contentShape(Rectangle())
        } else {
            FreeloaderToolbarIcon(systemName: "terminal")
        }
    }
}

/// Aire entre los extremos del grupo de botones y el primer y último icono.
enum ToolbarEdgeMargin {
    static let key = "toolbar.edgeMargin"
}

struct ToolbarEdgeSpacer: View {
    @AppStorage(ToolbarEdgeMargin.key) private var margin = 0.0

    var body: some View {
        if margin > 0 { Color.clear.frame(width: margin, height: 1).accessibilityHidden(true) }
    }
}

struct ToolbarExtrasSection: View {
    @AppStorage(SearchButton.key) private var search = false
    @AppStorage(TerminalButtonIcon.key) private var appIcon = false
    @AppStorage(ToolbarEdgeMargin.key) private var margin = 0.0

    var body: some View {
        Section("Search button and look") {
            HStack(spacing: 10) {
                ToolbarEdgeSpacer()
                if search { FreeloaderToolbarIcon(systemName: "magnifyingglass") }
                TerminalToolbarIcon()
                FreeloaderToolbarIcon(systemName: "arrow.clockwise")
                ToolbarEdgeSpacer()
            }
            .padding(.vertical, 4)
            .background(.quaternary, in: Capsule())
            .accessibilityHidden(true)
            Toggle(isOn: $search) {
                Label("Magnifier button that opens search", systemImage: "magnifyingglass")
                Text("The search bar stays hidden and opens only in the tab where you press it.")
            }
            Toggle(isOn: $appIcon) {
                Label("Use your terminal’s icon on the Terminal button", systemImage: "terminal")
            }
            LabeledContent {
                HStack {
                    Slider(value: $margin, in: 0...16, step: 2)
                    Text("\(Int(margin)) pt").monospacedDigit().frame(width: 50, alignment: .trailing)
                }
            } label: { Label("Space at both ends of the buttons", systemImage: "arrow.left.and.right") }
        }
    }
}
