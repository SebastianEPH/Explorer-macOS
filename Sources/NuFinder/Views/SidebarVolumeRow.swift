import SwiftUI

/// Fork: fila de un disco en «Ubicaciones» (interno, externo, de red).
/// En el original era un botón `.plain` con una `ProgressView` dentro: el clic no llegaba al
/// botón (ni sobre el nombre, ni en la barra, ni en el hueco de la fila) y había que cambiar de
/// ventana para que hiciera caso. Ahora es como las filas de favoritos: toda la fila es el botón
/// (`SidebarRowButtonStyle`, con resalte al pasar el ratón y la carpeta abierta marcada) y la
/// barra de espacio usado se dibuja con formas de SwiftUI, sin vista de AppKit que se quede el clic.
struct SidebarVolumeRow: View {
    let name: String
    let symbol: String
    var url: URL? = nil // Fork: para el icono elegido (`DiskIcons`)
    let usedFraction: Double?
    let isCurrent: Bool
    let ejectHelp: String?
    let open: () -> Void
    let eject: () -> Void
    @ObservedObject private var ejecting = EjectingDisks.shared
    @AppStorage(DiskIcons.startupAppleKey) private var startupApple = false
    @AppStorage(DiskIcons.versionKey) private var iconsVersion = 0

    private var isEjecting: Bool { url.map(ejecting.contains) ?? false }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(name, systemImage: url.map { DiskIcons.symbol(for: $0, default: symbol) } ?? symbol)
                        .lineLimit(1)
                    if let usedFraction {
                        VolumeUsageBar(fraction: usedFraction)
                    }
                }
            }
            .buttonStyle(SidebarRowButtonStyle(isCurrent: isCurrent))
            if let ejectHelp {
                // Sin `.help(...)`: en una fila de la lista, la etiqueta flotante se quedaba el clic
                // de toda la fila y el disco no se abría (era el fallo de los discos externos).
                Button(action: eject) {
                    Image(systemName: isEjecting ? "hourglass" : "eject.fill") // reloj de arena mientras se expulsa
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isEjecting ? .secondary : .primary)
                .disabled(isEjecting)
                .accessibilityLabel(Text(ejectHelp))
            }
        }
    }
}

/// Barra fina de espacio usado (como la `ProgressView` mini del original, sin AppKit).
struct VolumeUsageBar: View {
    let fraction: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color)
                    .frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
        }
        .frame(height: 4)
        .allowsHitTesting(false)
    }
}
