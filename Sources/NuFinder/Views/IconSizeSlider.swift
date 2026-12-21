import SwiftUI

/// Fork: barra para elegir el tamaño de los iconos, abajo a la izquierda en la barra de estado
/// (como el control de tamaño del Finder). Moverla pasa a la vista de iconos y guarda el tamaño
/// para esta carpeta, igual que «Ver ▸ Iconos grandes…». `statusBar.iconSlider` apagado = original.
enum IconSizeSlider {
    static let key = "statusBar.iconSlider"
    static let range: ClosedRange<Double> = 32...128
}

struct IconSizeSliderView: View {
    @ObservedObject var browser: BrowserModel
    @State private var value: Double = 64

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "photo").font(.system(size: 9)).foregroundStyle(.secondary)
            Slider(value: Binding(get: { value }, set: { new in
                value = new
                if browser.viewMode != .icons { browser.viewMode = .icons }
                WindowsFolderViews.setIconSize(new, for: browser)
                browser.objectWillChange.send()
            }), in: IconSizeSlider.range)
            .controlSize(.mini)
            .frame(width: 110)
            Image(systemName: "photo").font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .help(Text("Icon size"))
        .onAppear { value = WindowsFolderViews.effectiveIconSize(for: browser) }
        .onChange(of: browser.currentURL) { _, _ in value = WindowsFolderViews.effectiveIconSize(for: browser) }
    }
}

struct IconSizeSliderToggle: View {
    @AppStorage(IconSizeSlider.key) private var on = false
    @State private var preview = 64.0

    var body: some View {
        Toggle(isOn: $on) {
            Label("Icon size bar (bottom left)", systemImage: "slider.horizontal.3")
            Text("A bar at the bottom left to make the icons bigger or smaller; it remembers the size for each folder.")
        }
        HStack(spacing: 6) {
            Image(systemName: "photo").font(.system(size: 9))
            Slider(value: $preview, in: IconSizeSlider.range).controlSize(.mini).frame(width: 110)
            Image(systemName: "photo").font(.system(size: 14))
            Image(systemName: "doc.fill").font(.system(size: preview / 4))
                .frame(width: 34, height: 34)
        }
        .foregroundStyle(.secondary)
        .disabled(!on)
        .opacity(on ? 1 : 0.4)
    }
}
