import SwiftUI

/// Fork: estilo de los botones de la barra de arriba.
/// `toolbar.iconStyle`: "color" = botones de color del autor (original), "apple" = iconos sin fondo como en el Finder.
enum ToolbarIconStyle {
    static let key = "toolbar.iconStyle"
    static var isApple: Bool { UserDefaults.standard.string(forKey: key) == "apple" }
}

/// Icono al estilo de macOS: símbolo monocromo, sin fondo; al pasar el ratón, un fondo gris suave.
struct AppleToolbarIcon: View {
    let systemName: String
    var isActive = false
    var badge = 0
    @State private var isHovering = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.78)))
            .frame(width: 30, height: 26)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isActive ? 0.10 : (isHovering ? 0.07 : 0)))
            }
            .overlay(alignment: .topTrailing) {
                if badge > 0 {
                    Text(badge > 9 ? "9+" : "\(badge)")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(minWidth: 13, minHeight: 13)
                        .background(Color.accentColor, in: Capsule())
                        .offset(x: 3, y: -3)
                }
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

/// Selector en Ajustes → Apariencia → Botones de la barra, con vista previa.
struct ToolbarIconStylePicker: View {
    @AppStorage(ToolbarIconStyle.key) private var style = "color"
    private let symbols = ["rectangle.split.2x1", "terminal", "list.bullet", "arrow.up.arrow.down", "eye", "arrow.clockwise"]

    var body: some View {
        Picker(selection: $style) {
            Text("macOS (no background)").tag("apple")
            Text("Colored buttons").tag("color")
        } label: {
            Label("Button style", systemImage: "square.grid.2x2")
            Text("“macOS” draws the icons like Finder: no background, gray when the mouse is over them. The colors below only apply to colored buttons.")
        }
        .pickerStyle(.segmented)
        PathSortToggle()
        SettingsPreviewBox(title: "Preview: button style") {
            HStack(spacing: 12) {
                ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                    HStack(spacing: 6) {
                        ForEach(symbols, id: \.self) { FreeloaderToolbarIcon(systemName: $0) }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.96), in: RoundedRectangle(cornerRadius: 8))
                    .environment(\.colorScheme, scheme)
                }
            }
        }
    }
}

/// Fork: botón de ordenar (flechas) a la derecha de la ruta. `toolbar.showsPathSort`; encendido = original.
struct PathSortToggle: View {
    @AppStorage("toolbar.showsPathSort") private var shows = true
    var body: some View {
        Toggle(isOn: $shows) {
            Label("Sort button next to the path", systemImage: "arrow.up.arrow.down")
            Text("The arrows button with a menu at the right of the path. “Sort” in the top bar does the same.")
        }
    }
}
