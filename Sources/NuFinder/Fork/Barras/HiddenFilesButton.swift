import SwiftUI

/// Fork: botón «Archivos ocultos» en la barra de arriba (ojo). Muestra u oculta los archivos
/// que empiezan por «.» (.github, .gitignore…) y los marcados como ocultos por macOS, y lo
/// recuerda (`view.hiddenByDefault`) para todas las ventanas. `toolbar.showsHiddenFiles`;
/// apagado = original.
enum HiddenFilesButton {
    static let key = "toolbar.showsHiddenFiles"

    @MainActor
    static func press(from browser: BrowserModel) {
        let show = !browser.showsHiddenFiles
        if !UserDefaults.standard.bool(forKey: WindowSplitPanes.cleanKey) { // ventanas independientes: solo esta
            UserDefaults.standard.set(show, forKey: BehaviorSettings.hiddenByDefaultKey)
        }
        apply(show, to: browser)
    }

    @MainActor
    static func apply(_ show: Bool, to browser: BrowserModel) {
        guard browser.showsHiddenFiles != show else { return }
        browser.showsHiddenFiles = show
        browser.reload()
    }
}

struct HiddenFilesToolbarButton: View {
    @AppStorage(HiddenFilesButton.key) private var shows = false
    @ObservedObject var browser: BrowserModel

    var body: some View {
        if shows && !PageToolbar.hidesFolderButtons(at: browser.currentURL) { // Fork: no en las páginas
            Button {
                HiddenFilesButton.press(from: browser)
            } label: {
                FreeloaderToolbarIcon(systemName: browser.showsHiddenFiles ? "eye" : "eye.slash")
                    .toolbarTip(browser.showsHiddenFiles ? String(localized: "Hide Hidden Files") : String(localized: "Show Hidden Files"))
            }
            .buttonStyle(.plain)
        }
    }
}

/// Mantiene cada ventana al día con la opción guardada (si se cambia en otra ventana o en Ajustes).
struct HiddenFilesSync: ViewModifier {
    @AppStorage(BehaviorSettings.hiddenByDefaultKey) private var showHidden = false
    let browser: BrowserModel

    func body(content: Content) -> some View {
        content.onChange(of: showHidden) { _, value in HiddenFilesButton.apply(value, to: browser) }
    }
}

extension View {
    func hiddenFilesSync(_ browser: BrowserModel) -> some View { modifier(HiddenFilesSync(browser: browser)) }
}

/// Vista vacía que engancha `HiddenFilesSync` a un panel con una sola línea.
struct HiddenFilesSyncAnchor: View {
    let browser: BrowserModel
    var body: some View { Color.clear.frame(width: 0, height: 0).hiddenFilesSync(browser) }
}
