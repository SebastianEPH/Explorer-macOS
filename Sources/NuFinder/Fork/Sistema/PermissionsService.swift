import AppKit
import ApplicationServices
import SwiftUI

/// Fork: Ajustes → Permisos. Muestra qué permisos de macOS tiene Explorer y permite pedirlos.
/// macOS no deja concederlos desde la app: «Solicitar» muestra el aviso del sistema y, en los tres que no
/// tienen aviso (`needsGuide`), abre Configuración del Sistema con los pasos al lado (`PermissionGuide`).
enum PermissionKind: String, CaseIterable, Identifiable {
    case fullDisk, accessibility, folders, volumes, localNetwork, appManagement, finder, systemEvents, iTerm

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .fullDisk: "Full Disk Access"
        case .accessibility: "Accessibility"
        case .folders: "Desktop, Documents and Downloads"
        case .volumes: "External and Network Drives"
        case .localNetwork: "Local Network"
        case .appManagement: "App Management"
        case .finder: "Automation: Finder"
        case .systemEvents: "Automation: System Events"
        case .iTerm: "Automation: iTerm"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .fullDisk: "For the Trash, Mail, Safari and other folders macOS protects. Your folders and drives work with the prompts above."
        case .accessibility: "Optional: bring the new iTerm window to the front and take it out of full screen."
        case .folders: "Open your personal folders. Not needed if Full Disk Access is on."
        case .volumes: "Open USB drives, disks and network shares without being asked each time."
        case .localNetwork: "Connect to computers on your Wi‑Fi (SMB and FTP servers) and test your own server."
        case .appManagement: "Let Explorer replace itself in Applications when it updates."
        case .finder: "Close Finder and ask it for things when Explorer replaces it."
        case .systemEvents: "Control windows through System Events."
        case .iTerm: "Open a new iTerm window in the current folder."
        }
    }

    var settingsURL: URL? {
        let base = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" // el que indica Apple desde macOS 13
        switch self {
        case .fullDisk: return URL(string: base + "Privacy_AllFiles")
        case .accessibility: return URL(string: base + "Privacy_Accessibility")
        case .folders: return URL(string: base + "Privacy_FilesAndFolders")
        case .volumes: return URL(string: base + "Privacy_FilesAndFolders")
        case .localNetwork: return URL(string: base + "Privacy_LocalNetwork")
        case .appManagement: return URL(string: base + "Privacy_AppBundles")
        case .finder, .systemEvents, .iTerm: return URL(string: base + "Privacy_Automation")
        }
    }
}

enum PermissionState {
    case granted, denied, unknown

    var symbol: String {
        switch self {
        case .granted: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .granted: .green
        case .denied: .red
        case .unknown: .secondary
        }
    }
}

enum PermissionsService {
    private static let bundleIDs: [PermissionKind: String] = [
        .systemEvents: "com.apple.systemevents",
        .iTerm: "com.googlecode.iterm2",
        .finder: "com.apple.finder"
    ]

    /// Comprueba sin mostrar avisos (puede tardar: llamar fuera del hilo principal).
    static func state(of kind: PermissionKind) -> PermissionState {
        switch kind {
        case .fullDisk:
            return fullDiskState(probes: fullDiskProbes)
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .folders:
            if state(of: .fullDisk) == .granted { return .granted }
            if let answers = answers(of: kind) { return remembering(kind, combined(answers, all: true)) }
            // Leer las tres carpetas no muestra avisos si ya se respondió; si alguna falla, falta permiso.
            let home = FileManager.default.homeDirectoryForCurrentUser
            let readable = ["Desktop", "Documents", "Downloads"].allSatisfy {
                (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent($0).path)) != nil
            }
            return readable ? .granted : .denied
        case .volumes:
            if state(of: .fullDisk) == .granted { return .granted }
            if let answers = answers(of: kind) { return combined(answers, all: false) } // extraíbles y de red: puede que solo se usen unos
            let volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
                .filter { $0.path != "/" }
            guard !volumes.isEmpty else { return .unknown } // no hay discos conectados para comprobarlo
            return volumes.allSatisfy { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) != nil } ? .granted : .denied
        case .appManagement:
            return answers(of: kind).map { combined($0, all: true) } ?? appManagementState()
        case .localNetwork:
            return remembering(kind, localNetworkState())
        case .finder, .systemEvents, .iTerm:
            return remembering(kind, automationState(bundleIDs[kind]!, ask: false))
        }
    }

    static func rememberKey(_ kind: PermissionKind) -> String { "permissions.granted.\(kind.rawValue)" }

    /// La automatización solo se puede comprobar con la otra app abierta (y la red, con algún equipo que
    /// responda): lo ya visto concedido sigue concedido hasta que macOS diga que no.
    static func remembering(_ kind: PermissionKind, _ state: PermissionState, defaults: UserDefaults = .standard) -> PermissionState {
        switch state {
        case .granted: defaults.set(true, forKey: rememberKey(kind))
        case .denied: defaults.removeObject(forKey: rememberKey(kind))
        case .unknown: return defaults.bool(forKey: rememberKey(kind)) ? .granted : .unknown
        }
        return state
    }

    /// Una carpeta puede abrirse sin que macOS apunte ningún permiso (p. ej. Descargas con la marca
    /// `com.apple.macl`): no sale ventana y se pedía para siempre. Si todas se dejan leer, concedido.
    static func rememberIfReadable(_ kind: PermissionKind, _ folders: [URL], defaults: UserDefaults = .standard) {
        let readable = folders.map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) != nil }
        if !readable.contains(false) { defaults.set(true, forKey: rememberKey(kind)) }
    }

    /// Lo que macOS tiene apuntado, sin preguntar nada: leer las carpetas para comprobarlo lanzaba el aviso solo con
    /// abrir esta página, y todas las filas se quedaban en «?» hasta responderlo. nil = esta versión no lo ofrece.
    private static func answers(of kind: PermissionKind) -> [PermissionState]? {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW), let symbol = dlsym(library, "TCCAccessPreflight") else { return nil }
        let preflight = unsafeBitCast(symbol, to: Preflight.self)
        return services(of: kind).map { service in
            switch preflight("kTCCService\(service)" as CFString, nil) {
            case 0: .granted
            case 1: .denied
            default: .unknown // nunca se ha preguntado
            }
        }
    }

    /// Una fila puede juntar varios permisos: con uno rechazado, rechazado; `all` = tienen que estar todos.
    static func combined(_ states: [PermissionState], all: Bool) -> PermissionState {
        if states.contains(.denied) { return .denied }
        return (all ? states.allSatisfy { $0 == .granted } : states.contains(.granted)) ? .granted : .unknown
    }

    static var hasExternalVolumes: Bool {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []).contains { $0.path != "/" }
    }

    /// Los servicios de macOS que guardan la respuesta de cada permiso.
    static func services(of kind: PermissionKind) -> [String] {
        switch kind {
        case .fullDisk: ["SystemPolicyAllFiles"]
        case .accessibility: ["Accessibility"]
        case .folders: ["SystemPolicyDesktopFolder", "SystemPolicyDocumentsFolder", "SystemPolicyDownloadsFolder"]
        case .volumes: ["SystemPolicyRemovableVolumes", "SystemPolicyNetworkVolumes"]
        case .appManagement: ["SystemPolicyAppBundles"]
        case .finder, .systemEvents, .iTerm: ["AppleEvents"]
        case .localNetwork: [] // se guarda en otro sitio
        }
    }

    /// Olvida la respuesta anterior de Explorer (solo la suya): tras un «No permitir», o si se dio a una versión
    /// firmada de otra forma, macOS ya no volvía a preguntar.
    static func reset(_ kind: PermissionKind) {
        guard let id = Bundle.main.bundleIdentifier, Bundle.main.bundlePath.hasPrefix("/Applications/") else { return } // nunca en pruebas
        UserDefaults.standard.removeObject(forKey: rememberKey(kind))
        for service in servicesToReset(services(of: kind), answers: answers(of: kind)) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, id]
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil { process.waitUntilExit() }
        }
    }

    /// Solo se olvida lo rechazado: borrar la fila entera quitaba también lo ya concedido (con
    /// Descargas rechazada se perdían Documentos y Escritorio, y macOS volvía a preguntar por ellas).
    static func servicesToReset(_ services: [String], answers: [PermissionState]?) -> [String] {
        guard let answers, answers.count == services.count else { return services }
        return zip(services, answers).filter { $0.1 == .denied }.map(\.0)
    }

    /// Pide con el aviso de macOS los que lo tienen. Tarda lo que se tarde en responder: fuera del hilo principal.
    static func ask(_ kind: PermissionKind) -> PermissionState {
        if state(of: kind) == .denied {
            let automation: [PermissionKind] = [.finder, .systemEvents, .iTerm]
            let kept = automation.contains(kind) ? automation.filter { $0 != kind && state(of: $0) == .granted } : []
            reset(kind)
            request(kind)
            kept.forEach(request) // la automatización se olvida toda junta: se vuelve a pedir la que ya estaba concedida
        } else {
            request(kind)
        }
        return state(of: kind)
    }

    /// Hace lo que provoca el aviso de macOS.
    private static func request(_ kind: PermissionKind) {
        switch kind {
        case .fullDisk, .appManagement, .accessibility:
            break // sin aviso: `PermissionGuide`
        case .localNetwork:
            // Intentar conectar a un equipo de la red hace que macOS pregunte la primera vez.
            if localNetworkState() != .granted { Thread.sleep(forTimeInterval: 2) }
        case .volumes:
            // Leer cada volumen hace que macOS muestre su aviso (externos y de red).
            let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
            for volume in volumes where volume.path != "/" {
                _ = try? FileManager.default.contentsOfDirectory(atPath: volume.path)
            }
        case .folders:
            // Leer cada carpeta hace que macOS muestre su aviso la primera vez.
            let home = FileManager.default.homeDirectoryForCurrentUser
            rememberIfReadable(kind, ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0) })
        case .finder, .systemEvents, .iTerm:
            let id = bundleIDs[kind]!
            if NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
               let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.openApplication(at: app, configuration: config)
                Thread.sleep(forTimeInterval: 1.5)
            }
            _ = automationState(id, ask: true)
        }
    }

    /// El acceso completo al disco no se nota en la app abierta hasta reiniciarla, pero sí en un programa que ella lance.
    static func isGrantedForNewProcesses(_ kind: PermissionKind) -> Bool {
        guard kind == .fullDisk, let folder = fullDiskProbes.first(where: { $0.pathExtension.isEmpty && FileManager.default.fileExists(atPath: $0.path) }) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ls")
        process.arguments = [folder.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    static func open(_ kind: PermissionKind) {
        if kind == .fullDisk { touchProtectedFiles() }
        if let url = kind.settingsURL { NSWorkspace.shared.open(url) }
    }

    /// Antes de macOS 27.3 una app solo salía en la lista de «Acceso total al disco» cuando había intentado
    /// leer algo protegido (desde 27.3 hay que añadirla con «+»). Se intenta (sin efecto si no hay permiso) antes de abrir el panel.
    private static func touchProtectedFiles() {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        for relative in ["Application Support/com.apple.TCC/TCC.db", "Safari/Bookmarks.plist",
                         "Mail", "Messages", "Safari", "Cookies"] {
            let url = library.appendingPathComponent(relative)
            _ = try? FileHandle(forReadingFrom: url).readData(ofLength: 1)
            _ = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        }
    }

    /// Sitios que solo se pueden leer con Acceso total al disco. Antes se miraba solo el TCC.db del
    /// usuario, que en macOS 27 ya no existe (salía «sin permiso» aunque estuviera concedido).
    static var fullDiskProbes: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
                home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
                home.appendingPathComponent("Library/Safari"),
                home.appendingPathComponent("Library/Mail"),
                home.appendingPathComponent("Library/Messages")]
    }

    /// Concedido si se puede leer alguno de los que existen; denegado si ninguno; no se sabe si no existe ninguno.
    static func fullDiskState(probes: [URL]) -> PermissionState {
        let fm = FileManager.default
        var sawExisting = false
        for url in probes {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            sawExisting = true
            let readable = isDirectory.boolValue
                ? (try? fm.contentsOfDirectory(atPath: url.path)) != nil
                : (try? FileHandle(forReadingFrom: url))?.readData(ofLength: 1).isEmpty == false
            if readable { return .granted }
        }
        return sawExisting ? .denied : .unknown
    }

    /// Red local: conectar a la IP de red de este Mac (o al router). Sin permiso, macOS responde
    /// «No route to host» (EHOSTUNREACH) aunque el equipo esté ahí.
    static func localNetworkState() -> PermissionState {
        let targets = FTPSettings.localAddresses() + [defaultGateway()].compactMap { $0 }
        guard !targets.isEmpty else { return .unknown }
        var sawBlocked = false
        for host in targets {
            for port: UInt16 in [445, 80, 53, 22] {
                switch tcpProbe(host, port) {
                case .connected, .refused: return .granted // llegó al equipo (abierto o cerrado, da igual)
                case .unreachable: sawBlocked = true
                case .timeout: continue
                }
            }
        }
        return sawBlocked ? .denied : .unknown
    }

    private enum Probe { case connected, refused, unreachable, timeout }

    private static func tcpProbe(_ host: String, _ port: UInt16) -> Probe {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .timeout }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if result == 0 { return .connected }
        if errno == EHOSTUNREACH || errno == ENETUNREACH { return .unreachable }
        if errno == ECONNREFUSED { return .refused }
        guard errno == EINPROGRESS else { return .timeout }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, 800) > 0 else { return .timeout }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length)
        switch error {
        case 0: return .connected
        case ECONNREFUSED: return .refused
        case EHOSTUNREACH, ENETUNREACH: return .unreachable
        default: return .timeout
        }
    }

    private static func defaultGateway() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/route")
        process.arguments = ["-n", "get", "default"]
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.split(separator: "\n").first { $0.contains("gateway:") }?
            .split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Gestión de apps: macOS impide cambiar paquetes de apps sin ese permiso. Se prueba poniendo y
    /// quitando un atributo extendido propio en Explorer.app (no toca la firma ni el contenido).
    static func appManagementState() -> PermissionState {
        let path = Bundle.main.bundlePath
        guard path.hasPrefix("/Applications/") else { return .unknown } // pruebas / swift run
        let name = "com.explorer.permission-check"
        let ok = setxattr(path, name, "1", 1, 0, 0) == 0
        if ok { removexattr(path, name, 0) }
        return ok ? .granted : .denied
    }

    private static func automationState(_ bundleID: String, ask: Bool) -> PermissionState {
        var target = AEAddressDesc()
        let status: OSStatus = bundleID.withCString { pointer in
            guard AECreateDesc(typeApplicationBundleID, pointer, strlen(pointer), &target) == noErr else {
                return OSStatus(-1)
            }
            defer { AEDisposeDesc(&target) }
            return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask)
        }
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unknown // aún no se ha preguntado, o la app no está abierta
        }
    }
}

/// Ajustes → Sistema → Permisos: primero los que macOS pide con un aviso; después los que hay que activar a mano.
struct PermissionsSection: View {
    @ObservedObject private var guide = PermissionGuide.shared
    @State private var states: [PermissionKind: PermissionState] = [:]
    /// Qué pasó al pulsar «Solicitar» en cada fila (antes no se decía nada y parecía no funcionar).
    @State private var results: [PermissionKind: String] = [:]
    @State private var asking = false

    private static let direct = PermissionKind.allCases.filter { !$0.needsGuide }

    var body: some View {
        PermissionRunnerSection() // Fork: «Solicitar todos», uno por uno
        Section {
            ForEach(Self.direct) { kind in
                row(kind) { ask([kind]) }
            }
            AdminPermissionRow() // Fork: permiso de administrador con Touch ID, recordado
            KeychainPermissionRow() // Fork: contraseñas de FTP en el Llavero, sin avisos sueltos
            HStack {
                Button("Check Again") { refresh() }
            }
        } header: {
            Text("With a prompt")
            Text("Press Request and answer the macOS prompt.")
        }
        Section {
            ForEach(PermissionKind.allCases.filter(\.needsGuide)) { kind in
                row(kind) { results[kind] = nil; byHand(kind) }
            }
        } header: {
            Text("By hand")
            Text("macOS doesn’t let any app grant these. Request opens the macOS window where you turn them on.")
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func row(_ kind: PermissionKind, request: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: (states[kind] ?? .unknown).symbol)
                .foregroundStyle((states[kind] ?? .unknown).color)
            VStack(alignment: .leading, spacing: 2) {
                if kind.needsGuide, let name = kind.systemName { Text(verbatim: name) } else { Text(kind.title) } // como se llama en la pantalla de macOS
                Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                if kind == .volumes, states[kind] == .unknown, results[kind] == nil, !PermissionsService.hasExternalVolumes {
                    Text("Connect an external or network drive to check it.").font(.caption).foregroundStyle(.secondary)
                }
                if let result = results[kind] ?? outcome(kind) {
                    Text(result).font(.caption).foregroundStyle(states[kind] == .granted ? Color.green : Color.orange)
                }
            }
            Spacer()
            if states[kind] != .granted { Button("Request", action: request).disabled(asking) }
            Button { PermissionsService.open(kind) } label: { Image(systemName: "gear") }
                .buttonStyle(.borderless)
                .help(Text("Open System Settings"))
        }
    }

    private func outcome(_ kind: PermissionKind) -> String? {
        guard let outcome = guide.outcome, outcome.kind == kind else { return nil }
        return outcome.state == .granted ? String(localized: "Granted.") : String(localized: "It isn’t on yet. Press Request to try again.")
    }

    /// Sin aviso propio: abre directamente lo que toca (o, si se elige, los pasos dentro de Explorer).
    private func byHand(_ kind: PermissionKind) {
        if UserDefaults.standard.bool(forKey: PermissionRunnerSection.guideKey) { guide.start(kind); return }
        Task.detached { PermissionRunner.openByHand(kind) }
    }

    /// De uno en uno: si no, los avisos de macOS se amontonan.
    private func ask(_ kinds: [PermissionKind]) {
        asking = true
        Task {
            for kind in kinds {
                results[kind] = String(localized: "Answer the macOS prompt…")
                let state = await Task.detached { PermissionsService.ask(kind) }.value
                states[kind] = state
                results[kind] = switch state {
                case .granted: String(localized: "Granted.")
                case .unknown where kind == .volumes && !PermissionsService.hasExternalVolumes: String(localized: "No external or network drive is connected right now.")
                case .unknown: String(localized: "macOS hasn’t answered. Press Request to try again.")
                case .denied: String(localized: "Not allowed. Press Request and macOS will ask you again.")
                }
                if state == .denied && kind == .localNetwork { results[kind] = nil; byHand(kind) } // este no se puede volver a preguntar
            }
            asking = false
            refresh()
        }
    }

    private func refresh() {
        for kind in PermissionKind.allCases { // cada fila por su cuenta: la que tarde no deja a las demás en «?»
            Task { states[kind] = await Task.detached { PermissionsService.state(of: kind) }.value }
        }
    }
}
