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

    static func writeDiscoverability(_ value: String) {
        CFPreferencesSetAppValue("DiscoverableMode" as CFString, value as CFString, "com.apple.sharingd" as CFString)
        CFPreferencesAppSynchronize("com.apple.sharingd" as CFString)
    }

    static func readDiscoverability() -> String? {
        CFPreferencesAppSynchronize("com.apple.sharingd" as CFString)
        return CFPreferencesCopyAppValue("DiscoverableMode" as CFString, "com.apple.sharingd" as CFString) as? String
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

/// Barra de arriba en AirDrop: solo atrás/adelante y el título, como el Finder (sin ruta, subir ni búsqueda).
struct AirDropTopBar: View {
    @EnvironmentObject private var browser: BrowserModel

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                Button { browser.goBack() } label: { Image(systemName: "chevron.left").frame(width: 30, height: 24) }
                    .disabled(!browser.canGoBack)
                Divider().frame(height: 16)
                Button { browser.goForward() } label: { Image(systemName: "chevron.right").frame(width: 30, height: 24) }
                    .disabled(!browser.canGoForward)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 4).padding(.vertical, 3)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            Text("AirDrop").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}

struct AirDropPageView: View {
    @State private var picture: NSImage?
    @State private var mode = AirDropPage.readDiscoverability() ?? "Contacts Only"
    @State private var isTargeted = false
    @State private var lastSent: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                avatar
                VStack(alignment: .leading, spacing: 2) {
                    Text("You’re using AirDrop as").font(.body).foregroundStyle(.secondary)
                    Text(NSFullUserName()).font(.title3.weight(.semibold))
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            Divider().padding(.horizontal, 20)
            VStack(spacing: 4) {
                Spacer()
                // Igual que el Finder: título y frase en el centro. macOS no deja a otras apps ver
                // quién hay cerca, así que en vez de la lista de personas se ofrece soltar archivos.
                Text("Drop files here to send them").font(.title3.weight(.semibold))
                Text("You choose who to send them to in the AirDrop window.").font(.callout).foregroundStyle(.secondary)
                if !lastSent.isEmpty {
                    Button("Send again") { AirDropPage.send(lastSent) }.padding(.top, 6)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("AirDrop lets you share instantly with people nearby.")
                HStack(spacing: 8) {
                    Text("Allow me to be discovered by:").foregroundStyle(Color.accentColor)
                    Picker("", selection: $mode) {
                        Text("No One").tag("Off")
                        Text("Contacts Only").tag("Contacts Only")
                        Text("Everyone").tag("Everyone")
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .onChange(of: mode) { _, new in apply(new) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            receive(providers)
            return true
        }
        .task {
            picture = await Task.detached { AirDropPage.accountPicture() }.value
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if let now = AirDropPage.readDiscoverability(), now != mode { mode = now }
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
            .frame(width: 52, height: 52)
            .clipShape(Circle())
            // Insignia redonda como la del Finder.
            Image(systemName: "dot.radiowaves.up.forward")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(Circle().stroke(Color.accentColor.opacity(0.6), lineWidth: 1.5))
                .offset(x: 2, y: 2)
        }
    }

    /// Cambia quién puede encontrarte; si macOS no lo acepta, abre su ajuste.
    private func apply(_ value: String) {
        guard AirDropPage.readDiscoverability() != value else { return }
        AirDropPage.writeDiscoverability(value)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if AirDropPage.readDiscoverability() != value { openAirDropSettings() }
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
