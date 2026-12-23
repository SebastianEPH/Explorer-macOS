import DiskArbitration
import SwiftUI

/// Fork: información de un disco (formato, si se puede escribir en él, capacidad, conexión), como
/// «Propiedades» en Windows. Clic derecho en el disco → «Información del disco…», y el formato a la
/// vista en «Este Mac». `disks.info` apagado = sin nada de esto, como antes.
struct DiskInfo: Equatable, Sendable {
    let name: String
    let path: String
    let fileSystem: String // «ntfs», «apfs»…: lo que dice macOS
    let format: String
    let isReadOnly: Bool
    let isExternal: Bool
    let isNetwork: Bool
    let total: Int64?
    let available: Int64?
    let connection: String?
    let model: String?
    let device: String

    static let key = "disks.info"

    /// Nombre corto del formato, el que se conoce.
    static func formatName(_ fileSystem: String, description: String?) -> String {
        switch fileSystem.lowercased() {
        case "apfs": return "APFS"
        case "ntfs": return "NTFS"
        case "exfat": return "exFAT"
        case "msdos": return ["FAT32", "FAT16", "FAT12"].first { description?.contains($0) ?? false } ?? "FAT"
        case "hfs": return "Mac OS Extended (HFS+)"
        case "smbfs": return "SMB"
        case "nfs": return "NFS"
        case "cd9660": return "ISO 9660 (CD/DVD)"
        case "udf": return "UDF (DVD)"
        default: return description ?? fileSystem.uppercased()
        }
    }

    /// Formato y si es de solo lectura, sin consultar nada más (para «Este Mac»).
    static func format(at url: URL) -> (name: String, fileSystem: String, isReadOnly: Bool, device: String)? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        let fileSystem = text(info.f_fstypename)
        let description = (try? url.resourceValues(forKeys: [.volumeLocalizedFormatDescriptionKey]))?.volumeLocalizedFormatDescription
        return (formatName(fileSystem, description: description), fileSystem, info.f_flags & UInt32(MNT_RDONLY) != 0, text(info.f_mntfromname))
    }

    /// En segundo plano: un disco de red caído puede tardar.
    static func load(_ url: URL) -> DiskInfo? {
        guard MountedDisks.isMounted(url), let format = format(at: url) else { return nil }
        let values = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeIsLocalKey])
        var details: [String: Any] = [:]
        if let session = DASessionCreate(nil), let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL) {
            details = DADiskCopyDescription(disk) as? [String: Any] ?? [:]
        }
        func detail(_ key: CFString) -> String? {
            (details[key as String] as? String).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        return DiskInfo(name: values?.volumeName ?? url.lastPathComponent, path: url.path, fileSystem: format.fileSystem,
                        format: format.name,
                        // El disco de arranque va sellado (solo lectura), pero sus datos se escriben con normalidad.
                        isReadOnly: format.isReadOnly && url.path != "/",
                        isExternal: MountedDisks.isExternal(url), isNetwork: values?.volumeIsLocal == false,
                        total: values?.volumeTotalCapacity.map(Int64.init), available: VolumeSpace.available(at: url),
                        connection: detail(kDADiskDescriptionDeviceProtocolKey), model: detail(kDADiskDescriptionDeviceModelKey),
                        device: format.device)
    }

    /// Qué se puede hacer con ese formato, en una frase.
    var advice: LocalizedStringKey? {
        switch (fileSystem.lowercased(), isReadOnly) {
        case ("ntfs", true): return "NTFS is the Windows format: macOS can read it but not write to it. You can copy files from this disk, but not save, move, rename or delete on it."
        case (_, true): return "You can copy files from this disk, but not save, move, rename or delete on it."
        case ("exfat", _): return "Works on Mac and Windows, for reading and writing."
        case ("msdos", _): return "Works on Mac and Windows, but each file can be 4 GB at most."
        case ("apfs", _), ("hfs", _): return "Mac format: Windows can’t open it without extra software."
        default: return nil
        }
    }
}

struct DiskInfoTarget: Identifiable, Equatable { let url: URL; var id: URL { url } }

struct DiskInfoView: View {
    let url: URL
    let close: () -> Void
    @State private var info: DiskInfo?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let info { DiskInfoContent(info: info) }
            else if failed { Text("This disk is no longer connected.").foregroundStyle(.secondary) }
            else { ProgressView().frame(maxWidth: .infinity) }
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            let url = url
            info = await BackgroundWork.run { DiskInfo.load(url) }
            failed = info == nil
        }
    }
}

struct DiskInfoContent: View {
    let info: DiskInfo

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: info.isNetwork ? "network" : info.isExternal ? "externaldrive.fill" : "internaldrive.fill")
                    .font(.system(size: 34)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: info.name).font(.title2.bold()).lineLimit(2)
                    Text(info.isNetwork ? "Network disk" : info.isExternal ? "External disk" : "Internal disk").foregroundStyle(.secondary)
                }
            }
            if let total = info.total, let free = info.available, total > 0 {
                VolumeUsageBar(fraction: Double(total - free) / Double(total))
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                row("Format", Text(verbatim: info.format).bold())
                row("Access", Text(info.isReadOnly ? "Read only" : "Read and write").foregroundStyle(info.isReadOnly ? .orange : .primary))
                if let total = info.total {
                    row("Capacity", Text(verbatim: size(total)))
                    if let free = info.available {
                        row("Used", Text(verbatim: size(max(0, total - free))))
                        row("Available", Text(verbatim: size(free)))
                    }
                }
                if let connection = info.connection { row("Connection", Text(verbatim: connection)) }
                if let model = info.model { row("Model", Text(verbatim: model)) }
                row("Path", Text(verbatim: info.path))
                row("Device", Text(verbatim: info.device))
            }
            .textSelection(.enabled)
            if let advice = info.advice {
                Label { Text(advice).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: info.isReadOnly ? "lock.fill" : "info.circle").foregroundStyle(info.isReadOnly ? .orange : .secondary)
                }
                .font(.callout)
            }
        }
    }

    private func row(_ label: LocalizedStringKey, _ value: Text) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            value
        }
    }
}

/// «Información del disco…» para los menús de clic derecho.
struct DiskInfoButton: View {
    let url: URL
    @ObservedObject var browser: BrowserModel
    @AppStorage(DiskInfo.key) private var enabled = false

    var body: some View {
        if enabled {
            Divider()
            Button("Disk Information…", systemImage: "info.circle") { browser.diskForInfo = DiskInfoTarget(url: url) }
        }
    }
}

private struct DiskRowMenu: ViewModifier {
    let url: URL
    let browser: BrowserModel
    let ejectTitle: String?
    let eject: () -> Void
    @AppStorage(DiskInfo.key) private var enabled = false

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button("Open in New Tab") { browser.newTab(at: url) }
                Button("Open in New Window") { WindowService.open(at: url) }
                DiskInfoButton(url: url, browser: browser)
                if let ejectTitle {
                    Divider()
                    Button(ejectTitle, systemImage: "eject", action: eject)
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Clic derecho en un disco de la barra lateral (en el original no había menú).
    func diskRowMenu(_ url: URL, browser: BrowserModel, ejectTitle: String?, eject: @escaping () -> Void) -> some View {
        modifier(DiskRowMenu(url: url, browser: browser, ejectTitle: ejectTitle, eject: eject))
    }

    func diskInfoSheet(_ browser: BrowserModel) -> some View {
        sheet(item: Binding(get: { browser.diskForInfo }, set: { browser.diskForInfo = $0 })) { target in
            DiskInfoView(url: target.url) { browser.diskForInfo = nil }
        }
    }
}

/// Ajustes → Apariencia → Barra lateral, junto a los iconos de los discos.
struct DiskInfoSection: View {
    @AppStorage(DiskInfo.key) private var enabled = false

    var body: some View {
        Section("Disk Information") {
            Toggle(isOn: $enabled) {
                Label("Show the information of each disk", systemImage: "info.circle")
                Text("Right-click a disk → “Disk Information…”: format, whether it can be written to, capacity and connection. “This Mac” also shows the format. Off: nothing, as before.")
            }
            if enabled {
                SettingsPreviewBox(title: "Preview") {
                    DiskInfoContent(info: DiskInfo(name: "USB", path: "/Volumes/USB", fileSystem: "ntfs", format: "NTFS", isReadOnly: true,
                                                   isExternal: true, isNetwork: false, total: 64_000_000_000, available: 20_000_000_000,
                                                   connection: "USB", model: nil, device: "/dev/disk4s1"))
                }
            }
        }
    }
}
