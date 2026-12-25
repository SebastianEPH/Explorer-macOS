import SwiftUI

/// Fork: iconos de los discos a elegir. El original pone a todos el mismo disco gris (interno/externo).
/// - `disks.startupApple`: el disco de arranque (el de macOS, «/») lleva una manzana.
/// - `disks.icons`: icono elegido para cada disco (por su ruta: «/» o «/Volumes/Nombre»).
/// Todo apagado/vacío = original. Se usa en la barra lateral y en «Este Mac».
enum DiskIcons {
    static let startupAppleKey = "disks.startupApple"
    static let iconsKey = "disks.icons"
    /// Sube al cambiar un icono: así la barra lateral se redibuja (`@AppStorage` no observa diccionarios).
    static let versionKey = "disks.iconsVersion"

    /// Iconos que se pueden elegir (SF Symbols).
    static var choices: [(symbol: String, name: LocalizedStringKey)] { [
        ("", "Automatic"),
        ("apple.logo", "Apple"),
        ("laptopcomputer", "Mac laptop"),
        ("desktopcomputer", "Mac desktop"),
        ("internaldrive", "Internal disk"),
        ("externaldrive", "External disk"),
        ("externaldrive.fill.badge.timemachine", "Time Machine"),
        ("memorychip", "SSD"),
        ("opticaldiscdrive", "Disc"),
        ("sdcard", "SD card"),
        ("server.rack", "Server"),
        ("gamecontroller", "Games"),
        ("photo.on.rectangle", "Photos"),
        ("film", "Videos"),
        ("music.note", "Music"),
        ("archivebox", "Backup"),
        ("briefcase", "Work"),
        ("star", "Star"),
    ] }

    static func custom(_ defaults: UserDefaults = .standard) -> [String: String] {
        defaults.dictionary(forKey: iconsKey) as? [String: String] ?? [:]
    }

    static func setCustom(_ symbol: String, for url: URL, defaults: UserDefaults = .standard) {
        var icons = custom(defaults)
        icons[url.standardizedFileURL.path] = symbol.isEmpty ? nil : symbol
        defaults.set(icons, forKey: iconsKey)
        defaults.set(defaults.integer(forKey: versionKey) + 1, forKey: versionKey)
    }

    /// Icono del disco: el elegido, la manzana si es el de arranque, o el de siempre.
    static func symbol(for url: URL, default fallback: String, defaults: UserDefaults = .standard) -> String {
        let path = url.standardizedFileURL.path
        if let chosen = custom(defaults)[path], !chosen.isEmpty { return chosen }
        if path == "/" && defaults.bool(forKey: startupAppleKey) { return "apple.logo" }
        return fallback
    }
}

/// Ajustes → Apariencia → Barra lateral → Iconos de los discos.
struct DiskIconsSection: View {
    @AppStorage(DiskIcons.startupAppleKey) private var startupApple = false
    @State private var volumes: [HomeVolume] = []
    @State private var version = 0

    var body: some View {
        Section("Disk Icons") {
            HStack(spacing: 16) {
                ForEach(volumes) { volume in
                    VStack(spacing: 4) {
                        Image(systemName: symbol(volume)).font(.title).frame(height: 30)
                            .foregroundStyle(Color.accentColor)
                        Text(verbatim: volume.name).font(.caption2).lineLimit(1)
                    }
                    .frame(width: 90)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .id(version)
            .accessibilityHidden(true)
            Toggle(isOn: $startupApple) {
                Label("Apple logo on the startup disk", systemImage: "apple.logo")
                Text("The disk macOS runs from shows an Apple instead of a gray disk, in the sidebar and in “This Mac”. Off: the gray disk, as before.")
            }
            ForEach(volumes) { volume in
                Picker(selection: Binding(
                    get: { DiskIcons.custom()[volume.url.standardizedFileURL.path] ?? "" },
                    set: { DiskIcons.setCustom($0, for: volume.url); version += 1 }
                )) {
                    ForEach(DiskIcons.choices, id: \.symbol) { choice in
                        Label(choice.name, systemImage: choice.symbol.isEmpty ? defaultSymbol(volume) : choice.symbol).tag(choice.symbol)
                    }
                } label: {
                    Label { Text(verbatim: volume.name) } icon: { Image(systemName: symbol(volume)) }
                    Text("Icon for this disk. “Automatic” keeps the usual one.")
                }
            }
        }
        .onAppear { volumes = HomeVolume.mounted() }
        .onChange(of: startupApple) { _, _ in version += 1 }
    }

    private func defaultSymbol(_ volume: HomeVolume) -> String {
        volume.isNetwork ? "network" : volume.isRemovable || volume.isEjectable ? "externaldrive" : "internaldrive"
    }

    private func symbol(_ volume: HomeVolume) -> String {
        DiskIcons.symbol(for: volume.url, default: defaultSymbol(volume))
    }
}
