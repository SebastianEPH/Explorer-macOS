import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork: «AirDrop» dentro de Explorer, como en el Finder: «Estás usando AirDrop como …» con la foto
/// de la cuenta y debajo la zona para soltar archivos. Es una ruta reservada que nunca existe
/// (`/.explorer-airdrop`), tratada como «Este Mac» (`HomePage.isHome`), así pestañas e historial valen.
/// macOS no deja a otras apps ver los equipos cercanos: al soltar o enviar sale el selector de AirDrop
/// del sistema. `sidebar.airDropInExplorer` apagado = como antes (envía la selección o abre el Finder).
enum AirDropPage {
    static let url = URL(filePath: "/.explorer-airdrop", directoryHint: .isDirectory)
    static let key = "sidebar.airDropInExplorer"
    static let symbol = "dot.radiowaves.left.and.right"

    static func isPage(_ url: URL) -> Bool { url.isFileURL && url.path == "/.explorer-airdrop" }
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    /// Abre la ventana de envío de AirDrop con esos archivos. false si no se puede.
    @discardableResult
    static func send(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return false }
        service.perform(withItems: urls)
        return true
    }

    /// «Nadie», «Solo contactos» o «Todos», según `com.apple.sharingd DiscoverableMode`.
    static func discoverability(_ raw: String?) -> LocalizedStringKey {
        switch raw {
        case "Everyone": "Everyone"
        case "Off": "No One"
        default: "Contacts Only"
        }
    }

    static func readDiscoverability() -> String? {
        CFPreferencesCopyAppValue("DiscoverableMode" as CFString, "com.apple.sharingd" as CFString) as? String
    }

    /// Foto de la cuenta de este Mac (la del inicio de sesión), sin pedir permisos.
    static func accountPicture() -> NSImage? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/dscl")
        process.arguments = [".", "-read", "/Users/\(NSUserName())", "JPEGPhoto"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return NSImage(data: hexData(text))
    }

    /// Convierte la salida de `dscl` («JPEGPhoto:\n ffd8ff…») en bytes.
    static func hexData(_ text: String) -> Data {
        let body = text.components(separatedBy: ":").last ?? ""
        var bytes = [UInt8]()
        var high: UInt8?
        for char in body.unicodeScalars {
            guard let value = UInt8(String(char), radix: 16) else { continue }
            if let h = high { bytes.append(h << 4 | value); high = nil } else { high = value }
        }
        return Data(bytes)
    }
}

struct AirDropPageView: View {
    @EnvironmentObject private var browser: BrowserModel
    @State private var picture: NSImage?
    @State private var mode = AirDropPage.readDiscoverability()
    @State private var isTargeted = false
    @State private var lastSent: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                avatar
                VStack(alignment: .leading, spacing: 2) {
                    Text("You’re using AirDrop as").foregroundStyle(.secondary)
                    Text(NSFullUserName()).font(.title2.bold())
                }
                Spacer()
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            Divider().padding(.horizontal, 32)
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: AirDropPage.symbol)
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                Text("Drop files here to send them").font(.title2.bold())
                Text("Drag files onto this window and choose who to send them to with AirDrop.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !lastSent.isEmpty {
                    Button("Send again") { AirDropPage.send(lastSent) }
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("Allow me to be discovered by:").foregroundStyle(.secondary)
                    Button { openAirDropSettings() } label: {
                        Text(AirDropPage.discoverability(mode))
                    }
                    .buttonStyle(.link)
                }
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            receive(providers)
            return true
        }
        .task {
            picture = await Task.detached { AirDropPage.accountPicture() }.value
            mode = AirDropPage.readDiscoverability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mode = AirDropPage.readDiscoverability()
        }
    }

    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())
            Image(systemName: AirDropPage.symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6))
                .offset(x: 4, y: 2)
        }
    }

    private func receive(_ providers: [NSItemProvider]) {
        // Como `InstantDrop`: todas las rutas del portapapeles del arrastre de una vez.
        let urls = (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty { lastSent = urls; AirDropPage.send(urls); return }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in lastSent = [url]; AirDropPage.send([url]) }
            }
        }
    }

    private func openAirDropSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Ajustes → Apariencia → Barra lateral: dónde abre «AirDrop».
struct AirDropPageToggle: View {
    @AppStorage(AirDropPage.key) private var inExplorer = false

    var body: some View {
        Toggle(isOn: $inExplorer) {
            Label("Open “AirDrop” inside Explorer", systemImage: AirDropPage.symbol)
            Text("Shows AirDrop in the window, like Finder: your name and photo, and a place to drop files to send them. Off: sends the selected files or opens Finder’s AirDrop window.")
        }
        AirDropPagePreview(inExplorer: inExplorer)
    }
}

struct AirDropPagePreview: View {
    let inExplorer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("You’re using AirDrop as").font(.caption2).foregroundStyle(.secondary)
                    Text(NSFullUserName()).font(.caption.bold())
                }
            }
            Divider()
            HStack {
                Spacer()
                VStack(spacing: 2) {
                    Image(systemName: AirDropPage.symbol).foregroundStyle(.secondary)
                    Text("Drop files here to send them").font(.caption2)
                }
                Spacer()
            }
        }
        .padding(8)
        .frame(height: 104)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
        .opacity(inExplorer ? 1 : 0.35)
    }
}
