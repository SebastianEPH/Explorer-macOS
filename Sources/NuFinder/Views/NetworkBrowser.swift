import AppKit
import Combine
import Network
import SwiftUI

/// Fork: «Red» de la barra lateral dentro de Explorer (antes abría la ventana Red del Finder).
/// Hoja en la propia ventana con:
///  · Conectado ahora: discos de red ya montados (clic = abrirlos aquí).
///  · Equipos en tu red: los que anuncian carpetas compartidas por SMB (Bonjour `_smb._tcp`,
///    lo mismo que mira el Finder). Clic → usuario/contraseña o invitado → sus carpetas → abrir.
///  · Mis conexiones: las guardadas en Ajustes → Red (SMB y FTP).
/// `sidebar.networkInExplorer` apagado = la ventana del Finder (como antes).
enum NetworkBrowserSettings {
    static let inExplorerKey = "sidebar.networkInExplorer"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: inExplorerKey) }
}

/// Pide la hoja «Red» para la ventana de `source`. Sin guardar el aviso (`PassthroughSubject`) y
/// con referencia débil, como `SplitOpenRequest`: una ventana nueva no recibe avisos viejos.
/// Fork: «Red» es una página de la propia ventana (ruta reservada `/.explorer-network`, como AirDrop):
/// no tapa nada, se puede cambiar de pestaña, volver atrás, etc.
enum NetworkPage {
    static let url = URL(filePath: "/.explorer-network", directoryHint: .isDirectory)
    static let symbol = "network"
    static func isPage(_ url: URL) -> Bool { url.isFileURL && url.path == "/.explorer-network" }
}

@MainActor
final class NetworkBrowserRequest {
    static let shared = NetworkBrowserRequest()
    struct Request { weak var source: BrowserModel? }
    let requests = PassthroughSubject<Request, Never>()
    func open(from source: BrowserModel) { requests.send(Request(source: source)) }
}

extension View {
    /// Fork: atiende «Red» de la barra lateral en esta ventana (una línea en `ContentView`).
    func networkBrowserReceiver(primary: BrowserModel, secondary: BrowserModel) -> some View {
        modifier(NetworkBrowserReceiver(primary: primary, secondary: secondary))
    }
}

private struct NetworkBrowserReceiver: ViewModifier {
    let primary: BrowserModel
    let secondary: BrowserModel
    @State private var shows = false

    func body(content: Content) -> some View {
        content
            .onReceive(NetworkBrowserRequest.shared.requests) { request in
                guard let source = request.source, source === primary || source === secondary else { return }
                shows = true
            }
            .sheet(isPresented: $shows) {
                NetworkBrowserView(browser: primary) { shows = false }
            }
    }
}

// MARK: Equipos de la red

/// Un equipo que comparte carpetas por SMB en la red local.
struct NeighborComputer: Identifiable, Hashable, Sendable {
    let name: String
    let endpoint: NWEndpoint?
    var id: String { name }
    var isThisMac: Bool { name == Host.current().localizedName }
}

@MainActor
final class NetworkNeighborhood: ObservableObject {
    @Published private(set) var computers: [NeighborComputer] = []
    @Published private(set) var searching = false
    private var stop: (() -> Void)?

    /// Busca equipos y avisa cada vez que cambia la lista; devuelve cómo parar.
    /// Se sustituye en pruebas (nunca buscar en la red de verdad desde una prueba).
    static var discover: @MainActor (@escaping @MainActor ([NeighborComputer]) -> Void) -> (() -> Void) = { update in
        let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            let found = results.compactMap { result -> NeighborComputer? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return NeighborComputer(name: name, endpoint: result.endpoint)
            }
            Task { @MainActor in update(found) }
        }
        browser.start(queue: .main)
        return { browser.cancel() }
    }

    /// Uno por nombre (el mismo equipo sale una vez por cada interfaz), ordenados, este Mac al final.
    nonisolated static func unique(_ found: [NeighborComputer]) -> [NeighborComputer] {
        var seen = Set<String>()
        return found.filter { seen.insert($0.name).inserted }
            .sorted { ($0.isThisMac ? 1 : 0, $0.name.localizedLowercase) < ($1.isThisMac ? 1 : 0, $1.name.localizedLowercase) }
    }

    func start() {
        guard stop == nil else { return }
        searching = true
        stop = Self.discover { [weak self] found in
            self?.computers = Self.unique(found)
            self?.searching = false
        }
        Task { [weak self] in // si no aparece nada en unos segundos, deja de decir «Buscando…»
            try? await Task.sleep(for: .seconds(4))
            self?.searching = false
        }
    }

    func end() { stop?(); stop = nil }

    /// Dirección IPv4 del equipo anunciado (para montar `smb://IP/carpeta`).
    nonisolated static func resolve(_ endpoint: NWEndpoint) async -> String? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock(); private var done = false
            func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        return await withCheckedContinuation { continuation in
            let parameters = NWParameters.tcp
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            let connection = NWConnection(to: endpoint, using: parameters)
            let once = Once()
            let finish: @Sendable (String?) -> Void = { host in
                guard once.take() else { return }
                connection.cancel()
                continuation.resume(returning: host)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint {
                        finish(Self.hostText(host))
                    } else { finish(nil) }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { finish(nil) }
        }
    }

    nonisolated static func hostText(_ host: NWEndpoint.Host) -> String {
        switch host {
        case let .name(name, _): return name
        case let .ipv4(address): return "\(address)".components(separatedBy: "%").first ?? "\(address)"
        case let .ipv6(address): return "[\("\(address)".components(separatedBy: "%").first ?? "\(address)")]"
        @unknown default: return "\(host)"
        }
    }
}

/// Carpetas que comparte un equipo SMB, leídas con `smbutil view` (sin ventanas de macOS).
enum SMBShareList {
    /// Solo las carpetas («Disk»): ni `IPC$` ni impresoras. Los nombres pueden llevar espacios.
    static func parse(_ text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let line = String(line)
            guard let match = line.range(of: #"\s{2,}(Disk|Pipe|Printer|Device)\b"#, options: .regularExpression) else { return nil }
            guard line[match].contains("Disk") else { return nil }
            let name = line[..<match.lowerBound].trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.hasSuffix("$") ? nil : name
        }
    }

    /// Se sustituye en pruebas.
    nonisolated(unsafe) static var run: @Sendable (_ host: String, _ user: String, _ password: String, _ guest: Bool) async -> (shares: [String], error: String?) = { host, user, password, guest in
        await Task.detached(priority: .userInitiated) { () -> ([String], String?) in
            let allowed = CharacterSet.alphanumerics
            let u = user.addingPercentEncoding(withAllowedCharacters: allowed) ?? user
            let p = password.addingPercentEncoding(withAllowedCharacters: allowed) ?? password
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/smbutil")
            process.arguments = guest ? ["view", "-G", "//\(host)"] : ["view", "//\(u):\(p)@\(host)"]
            let pipe = Pipe()
            process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return ([], "smbutil") }
            let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: killer)
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            killer.cancel()
            if process.terminationStatus == 0 { return (parse(text), nil) }
            if text.localizedCaseInsensitiveContains("authentication") { return ([], String(localized: "The server refused the user or password.")) }
            if text.localizedCaseInsensitiveContains("no route to host") {
                return ([], String(localized: "Explorer doesn’t have the Local Network permission. Settings → System → Permissions → Local Network → Request."))
            }
            let message = text.replacingOccurrences(of: "smbutil: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ([], message.isEmpty ? String(localized: "The server didn’t answer.") : message)
        }.value
    }
}

// MARK: Hoja

struct NetworkBrowserView: View {
    let browser: BrowserModel
    var embedded = false
    let close: () -> Void
    @StateObject private var neighborhood = NetworkNeighborhood()
    @ObservedObject private var store = NetworkStore.shared
    @State private var mounted: [URL] = []
    @State private var chosen: NeighborComputer?
    @State private var host: String?
    @State private var user = ""
    @State private var password = ""
    @State private var guest = false
    @State private var remember = true
    @State private var shares: [String]?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                list.frame(width: 280)
                Divider()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(width: embedded ? nil : 720, height: embedded ? nil : 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { neighborhood.start(); mounted = Self.mountedNetworkVolumes() }
        .onDisappear { neighborhood.end() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "network").font(.title2).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Network").font(.headline)
                Text("Computers and servers on your Wi‑Fi or network, and your saved connections.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !embedded {
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(Text("Close"))
            }
        }
        .padding(14)
    }

    private var list: some View {
        List {
            if !mounted.isEmpty {
                Section("Connected now") {
                    ForEach(mounted, id: \.self) { url in
                        row(url.lastPathComponent, "externaldrive.connected.to.line.below", detail: url.path) {
                            close(); browser.navigate(to: url)
                        }
                    }
                }
            }
            Section {
                ForEach(neighborhood.computers) { computer in
                    row(computer.name, computer.isThisMac ? "laptopcomputer" : "desktopcomputer",
                        detail: computer.isThisMac ? String(localized: "This Mac") : nil,
                        selected: chosen == computer) { choose(computer) }
                }
                if neighborhood.computers.isEmpty {
                    Text(neighborhood.searching ? "Searching…" : "No computers found. Check that they share folders and are on the same network.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                HStack { Text("Computers on your network"); if neighborhood.searching { ProgressView().controlSize(.mini) } }
            }
            Section("My connections") {
                let saved = store.config.servers.filter { !$0.host.isEmpty }
                ForEach(saved) { server in
                    row(server.title, server.kind == .ftp ? "network" : "externaldrive.connected.to.line.below",
                        detail: server.kind == .ftp ? "FTP" : "SMB") { connect(server) }
                }
                if saved.isEmpty {
                    Text("None yet. Add them in Settings → Network.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, _ symbol: String, detail: String? = nil, selected: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: symbol).lineLimit(1)
                Spacer()
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .buttonStyle(SidebarRowButtonStyle(isCurrent: selected))
    }

    @ViewBuilder private var detail: some View {
        if let chosen {
            Form {
                Section {
                    LabeledContent("Computer", value: chosen.name)
                    LabeledContent("Address") {
                        if let host { Text(verbatim: host).textSelection(.enabled) } else { ProgressView().controlSize(.small) }
                    }
                }
                Section("Log in") {
                    Toggle("As guest (no user)", isOn: $guest)
                    if !guest {
                        TextField("User", text: $user)
                        SecureField("Password", text: $password)
                    }
                    Toggle("Save in “My connections”", isOn: $remember)
                    Button(shares == nil ? "Show shared folders" : "Refresh folders") { listShares() }
                        .disabled(busy || host == nil || (!guest && user.isEmpty))
                }
                if let shares {
                    Section("Shared folders") {
                        ForEach(shares, id: \.self) { share in
                            Button { open(share) } label: {
                                Label(share, systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(SidebarRowButtonStyle())
                        }
                        if shares.isEmpty { Text("This computer doesn’t share any folder with this user.").foregroundStyle(.secondary) }
                    }
                }
                if busy { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "desktopcomputer").font(.system(size: 40)).foregroundStyle(.tertiary)
                Text("Choose a computer to see its shared folders.").foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Connect to Server…") { close(); browser.requestConnectToServer() }
            Button("Network Settings…") { close(); SettingsOpener.open(tab: "network", page: "smb") }
            Spacer()
            if !embedded { Button("Close", action: close) }
        }
        .padding(12)
    }

    // MARK: Acciones

    private func choose(_ computer: NeighborComputer) {
        chosen = computer
        shares = nil; error = nil; host = nil
        let saved = store.config.servers.first { $0.kind == .smb && ($0.name == computer.name || $0.host == computer.name) }
        user = saved?.user ?? ""
        guest = saved?.anonymous ?? false
        password = saved.flatMap { FTPSecrets.password(for: $0.id) } ?? ""
        guard let endpoint = computer.endpoint else { host = computer.name; return }
        Task {
            let resolved = await NetworkNeighborhood.resolve(endpoint)
            guard chosen == computer else { return }
            host = resolved
            if resolved == nil { error = String(localized: "Couldn’t reach this computer. Check that Explorer has the Local Network permission (Settings → System → Permissions).") }
        }
    }

    private func listShares() {
        guard let host else { return }
        busy = true; error = nil
        Task {
            let result = await SMBShareList.run(host, user, password, guest)
            busy = false
            shares = result.error == nil ? result.shares : nil
            error = result.error
        }
    }

    private func open(_ share: String) {
        guard let host, let chosen else { return }
        let server = SavedServer(kind: .smb, host: host, user: guest ? "" : user, anonymous: guest, path: share,
                                 name: "\(chosen.name) · \(share)")
        connect(server, password: password, remember: remember)
    }

    private func connect(_ server: SavedServer) {
        connect(server, password: FTPSecrets.password(for: server.id) ?? "", remember: true)
    }

    private func connect(_ server: SavedServer, password: String, remember: Bool) {
        close()
        let browser = browser
        Task {
            if let error = await NetworkBrowserView.connector(server, password, remember) { browser.errorMessage = error }
        }
    }

    /// Se sustituye en pruebas (no montar nada de verdad).
    nonisolated(unsafe) static var connector: @MainActor (SavedServer, String, Bool) async -> String? = { server, password, remember in
        await NetworkConnector.connect(server, password: password, remember: remember)
    }

    static func mountedNetworkVolumes() -> [URL] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes]) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == false }
    }
}

/// Ajustes → Apariencia → Barra lateral: dónde abre «Red».
struct NetworkBrowserToggle: View {
    @AppStorage(NetworkBrowserSettings.inExplorerKey) private var inExplorer = false

    var body: some View {
        Toggle(isOn: $inExplorer) {
            Label("Open “Network” inside Explorer", systemImage: "network")
            Text("Shows the computers on your network, their shared folders and your saved connections in Explorer. Off: opens Finder’s Network window.")
        }
        NetworkBrowserPreview(inExplorer: inExplorer)
    }
}

/// Vista previa: la hoja «Red» dibujada en pequeño, o la ventana del Finder si está apagado.
struct NetworkBrowserPreview: View {
    let inExplorer: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                caption("Computers on your network")
                line("desktopcomputer", "NAS", true)
                line("desktopcomputer", "PC-Oficina", false)
                caption("My connections")
                line("externaldrive.connected.to.line.below", "Servidor", false)
            }
            .padding(8)
            .frame(width: 150, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                caption("Shared folders")
                line("folder", "Fotos", false)
                line("folder", "Documentos", false)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 104)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
        .overlay {
            if !inExplorer {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor))
                    Label("Finder → Network", systemImage: "arrow.up.forward.app").foregroundStyle(.secondary)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func line(_ symbol: String, _ title: String, _ selected: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 10))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}
