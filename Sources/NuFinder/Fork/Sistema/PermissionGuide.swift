import AppKit
import SwiftUI

/// Fork: los permisos que macOS no deja pedir con un aviso (acceso completo al disco, control del Mac, gestión de apps).
/// Desde macOS 27.3 el enlace ya no llega hasta la lista, la app no sale sola en ella y hay que pasar por varias
/// preguntas: «Solicitar» dejaba a la persona perdida. Ahora la misma ventana de Ajustes se encoge al lado de la del
/// sistema con los pasos, se da cuenta sola de que ya está concedido y vuelve. (Sin ventanitas flotantes: estorbaban.)

// MARK: - Los nombres que se ven en pantalla

/// Los textos de Configuración del Sistema, leídos de macOS en el idioma del Mac: cambian según la versión y el país
/// («Acceso total al disco» en España, «Acceso completo al disco» en Latinoamérica). Escritos de memoria, no coincidían.
enum SystemSettingsNames {
    static let table = "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/Contents/Resources/Localizable.loctable"

    private static let texts = read(table)

    private static func read(_ path: String) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: path),
              let all = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return [:] }
        return pick(from: all, languages: systemLanguages)
    }

    /// Los idiomas del Mac, no el que se haya elegido para Explorer.
    private static var systemLanguages: [String] {
        CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? Locale.preferredLanguages
    }

    static func pick(from all: [String: Any], languages: [String]) -> [String: String] {
        let available = all.keys.filter { all[$0] is [String: Any] }
        let language = Bundle.preferredLocalizations(from: available, forPreferences: languages).first ?? "en"
        return (all[language] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
    }

    /// nil = esta versión de macOS no tiene ese texto (y, por tanto, ese paso).
    static func text(_ key: String) -> String? { texts[key] }

    static let app = read("/System/Applications/System Settings.app/Contents/Resources/InfoPlist.loctable")["CFBundleDisplayName"] ?? "System Settings"
}

extension PermissionKind {
    /// macOS no ofrece ningún aviso para estos: los activa la persona en Configuración del Sistema.
    var needsGuide: Bool { [.fullDisk, .accessibility, .appManagement].contains(self) }

    /// Cómo se llama en Configuración del Sistema.
    var systemName: String? {
        switch self {
        case .fullDisk: SystemSettingsNames.text("ALL_FILES")
        case .accessibility: SystemSettingsNames.text("ACCESSIBILITY")
        case .appManagement: SystemSettingsNames.text("APPLICATION_BUNDLES")
        case .localNetwork: SystemSettingsNames.text("LOCAL_NETWORK")
        default: nil
        }
    }

    /// Los pasos, con los nombres de los botones de esta versión de macOS.
    func steps(text: (String) -> String? = SystemSettingsNames.text) -> [String] {
        let quit = text("ALL_FILES_FDA_WARNING_QUIT_NOW") ?? text("QUIT_APP")
        let turnOn = String(localized: "Turn on Explorer and use your fingerprint or password. If it isn’t in the list, press + and choose it in Applications.")
        let choose = String(localized: "Press + below the list and choose Explorer in Applications.")
        func enter(_ name: String) -> String { String(localized: "Go into “\(name)”.") }
        func bypass(_ key: String) -> String? {
            text(key).map { String(localized: "Choose “\($0)”, confirm, and use your fingerprint or password.") }
        }
        let reopen = quit.map { String(localized: "If macOS offers “\($0)”, press it: Explorer opens again by itself.") }
        switch self {
        case .fullDisk:
            let first = enter(text("ALL_FILES") ?? "Full Disk Access")
            if let bypass = bypass("FDA_ASK_BYPASS") { return [first, choose, bypass] + [reopen].compactMap { $0 } }
            return [first, turnOn] + [reopen].compactMap { $0 }
        case .accessibility:
            return bypass("ACCESSIBILITY_ADD_BYPASS").map { [choose, $0] } ?? [turnOn]
        case .localNetwork:
            return [enter(text("LOCAL_NETWORK") ?? "Local Network"), String(localized: "Turn on Explorer.")]
        default:
            return [turnOn] + [reopen].compactMap { $0 }
        }
    }
}

// MARK: - Volver a abrirse

/// Para «Acceso completo al disco» macOS cierra Explorer («Salir ahora») y no lo vuelve a abrir. Mientras se siguen los
/// pasos, un guion espera a que se cierre y lo abre. No lo hace si lo cierra la persona, el instalador o al apagar el Mac.
enum PermissionReopener {
    static let flag = FileManager.default.temporaryDirectory.appendingPathComponent("com.explorer.permission")
    /// $1 = proceso, $2 = señal, $3 = app, $4 = con qué se abre. Deja de esperar a los 10 minutos.
    static let script = """
    n=0; while kill -0 "$1" 2>/dev/null; do [ -e "$2" ] && [ $n -lt 1200 ] || exit 0; n=$((n+1)); sleep 0.5; done
    [ -e "$2" ] && "$4" "$3"
    """

    @discardableResult
    static func arm(_ kind: PermissionKind, pid: Int32 = ProcessInfo.processInfo.processIdentifier, app: String = Bundle.main.bundlePath,
                    flag: URL = flag, opener: String = "/usr/bin/open") -> Process? {
        guard (try? Data(kind.rawValue.utf8).write(to: flag)) != nil else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", "\(pid)", flag.path, app, opener]
        return (try? process.run()) == nil ? nil : process
    }

    static func disarm(flag: URL = flag) { try? FileManager.default.removeItem(at: flag) }

    /// Al abrir: qué permiso se estaba activando cuando macOS cerró Explorer.
    static func take(flag: URL = flag, now: Date = Date()) -> PermissionKind? {
        defer { disarm(flag: flag) }
        guard let date = (try? FileManager.default.attributesOfItem(atPath: flag.path))?[.modificationDate] as? Date, now.timeIntervalSince(date) < 900,
              let data = FileManager.default.contents(atPath: flag.path) else { return nil }
        return PermissionKind(rawValue: String(decoding: data, as: UTF8.self))
    }

    /// ⌘Q no llega como orden de otra app; al cerrar sesión o apagar, la orden trae un motivo.
    static func shouldReopen(quitByAnotherApp: Bool, hasReason: Bool) -> Bool { quitByAnotherApp && !hasReason }

    /// «Reiniciar ahora»: lo cierra la persona, pero para volver.
    @MainActor static func restart() { isRestarting = true; NSApp.terminate(nil) }
    @MainActor private static var isRestarting = false

    /// Enganche de `applicationWillTerminate`.
    @MainActor static func appWillTerminate() {
        if isRestarting { return }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isQuit = event?.eventClass == AEEventClass(kCoreEventClass) && event?.eventID == AEEventID(kAEQuitApplication)
        let reason = event?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) ?? event?.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason))
        if !shouldReopen(quitByAnotherApp: isQuit, hasReason: reason != nil) { disarm() }
    }
}

// MARK: - La guía

@MainActor
final class PermissionGuide: ObservableObject {
    enum Status { case waiting, needsRestart, granted }

    /// Lo que toca macOS, sustituible en las pruebas (nunca abrir Configuración del Sistema ni borrar permisos desde una).
    struct System: Sendable {
        var prepare: @Sendable (PermissionKind) -> Void = { _ in } // no borrar permisos: podía quitar uno recién activado
        var open: @Sendable (PermissionKind) -> Void = { PermissionsService.open($0) }
        var state: @Sendable (PermissionKind) -> PermissionState = { PermissionsService.state(of: $0) }
        var grantedAfterRestart: @Sendable (PermissionKind) -> Bool = { PermissionsService.isGrantedForNewProcesses($0) }
        var arm: @Sendable (PermissionKind) -> Void = { PermissionReopener.arm($0) }
        var disarm: @Sendable () -> Void = { PermissionReopener.disarm() }
        var interval: Duration = .seconds(1)
    }

    static let shared = PermissionGuide()

    @Published private(set) var active: PermissionKind?
    @Published private(set) var status = Status.waiting
    /// Lo último que pasó, para contarlo en su fila al volver.
    @Published private(set) var outcome: (kind: PermissionKind, state: PermissionState)?
    weak var window: NSWindow?
    private var normalFrame: NSRect?
    private let system: System
    private var watcher: Task<Void, Never>?

    init(system: System = System()) { self.system = system }

    /// Desde cualquier sitio de la app (p. ej. la Papelera sin permiso): abre Ajustes con los pasos.
    func startFromAnywhere(_ kind: PermissionKind) {
        SettingsOpener.open(tab: "system", page: "permissions")
        guard UserDefaults.standard.bool(forKey: PermissionRunnerSection.guideKey) else { // sin pasos: directo
            Task.detached { PermissionRunner.openByHand(kind) }
            return
        }
        Task {
            for _ in 0..<30 where window?.isVisible != true { try? await Task.sleep(for: .milliseconds(100)) }
            start(kind)
        }
    }

    func start(_ kind: PermissionKind) {
        watcher?.cancel()
        if active == nil { normalFrame = window?.frame }
        active = kind; status = .waiting; outcome = nil
        let system = system
        watcher = Task { [weak self] in
            await Task.detached {
                system.prepare(kind) // la respuesta dada a una versión anterior ya no vale y confunde
                system.arm(kind)
                system.open(kind)
            }.value
            await self?.placeBesideSystemSettings()
            for _ in 0..<600 {
                try? await Task.sleep(for: system.interval)
                if Task.isCancelled { return }
                let (state, later) = await Task.detached { () -> (PermissionState, Bool) in
                    let state = system.state(kind)
                    return (state, state != .granted && system.grantedAfterRestart(kind))
                }.value
                if Task.isCancelled { return }
                if state == .granted { await self?.granted(kind); return }
                self?.status = later ? .needsRestart : .waiting
            }
            self?.stop()
        }
    }

    func openAgain() {
        guard let active else { return }
        let system = system
        Task { await Task.detached { system.open(active) }.value; await placeBesideSystemSettings() }
    }

    /// «Cancelar» o «Volver»: la ventana de Ajustes queda como estaba.
    func stop() {
        watcher?.cancel(); watcher = nil
        system.disarm()
        guard active != nil else { return }
        active = nil
        let frame = normalFrame; normalFrame = nil
        DispatchQueue.main.async { [weak self] in if let frame { self?.window?.setFrame(frame, display: true) } } // cuando ya se ve el contenido normal
    }

    private func granted(_ kind: PermissionKind) async {
        status = .granted
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: system.interval * 1.5) // que dé tiempo a verlo
        guard active == kind else { return }
        outcome = (kind, .granted)
        stop()
    }

    /// Enganche del arranque: si macOS cerró Explorer para aplicar el permiso, se vuelve al mismo sitio.
    func resume() {
        guard Bundle.main.bundleIdentifier != nil, let kind = PermissionReopener.take() else { return }
        let system = system
        Task {
            let state = await Task.detached { system.state(kind) }.value
            outcome = (kind, state)
            try? await Task.sleep(for: .seconds(0.8)) // después de que se abran las ventanas
            SettingsOpener.open(tab: "system", page: "permissions")
        }
    }

    // MARK: la ventana, al lado de la del sistema

    private func placeBesideSystemSettings() async {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        for _ in 0..<20 {
            if let other = Self.systemSettingsFrame() {
                let frame = Self.frame(size: window.frame.size, beside: other, in: screen.visibleFrame)
                window.setFrame(frame, display: true, animate: false)
                window.orderFrontRegardless() // sin quitarle el foco a la del sistema
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// A la derecha o a la izquierda, donde quepa entera; si no cabe, pegada al borde del lado con más sitio.
    nonisolated static func frame(size: CGSize, beside other: CGRect, in screen: CGRect, gap: CGFloat = 10) -> CGRect {
        let right = screen.maxX - other.maxX - gap, left = other.minX - screen.minX - gap
        let x: CGFloat
        if right >= size.width { x = other.maxX + gap }
        else if left >= size.width { x = other.minX - gap - size.width }
        else { x = right >= left ? screen.maxX - size.width : screen.minX }
        let y = min(max(other.maxY - size.height, screen.minY), screen.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private static func systemSettingsFrame() -> CGRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first?.frame.height else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier && window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 400 else { continue }
            return CGRect(x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height) // de arriba abajo → de abajo arriba
        }
        return nil
    }
}

// MARK: - Vistas

private struct PermissionGuideView: View {
    @ObservedObject var guide: PermissionGuide
    let kind: PermissionKind

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield").font(.title).foregroundStyle(Color.accentColor)
                if let name = kind.systemName { Text(verbatim: name).font(.title2.bold()) } else { Text(kind.title).font(.title2.bold()) }
            }
            Text("macOS doesn’t let any app ask for this one with a prompt. Follow these steps in “\(SystemSettingsNames.app)”, the window next to this one:")
                .foregroundStyle(.secondary)
            ForEach(Array(kind.steps().enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(index + 1)").font(.headline).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Circle().fill(Color.accentColor))
                    Text(verbatim: step).font(.title3)
                }
            }
            Divider()
            switch guide.status {
            case .waiting: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Waiting… Explorer notices by itself and comes back here.") }
            case .needsRestart: Label("Granted. Restart Explorer to use it.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .granted: Label("Granted.", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Cancel") { guide.stop() }.keyboardShortcut(.cancelAction)
                Spacer()
                if guide.status == .needsRestart {
                    Button("Restart Now") { PermissionReopener.restart() }.buttonStyle(.borderedProminent)
                } else {
                    Button("Open “\(SystemSettingsNames.app)” Again") { guide.openAgain() }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: false)
        .padding(20)
        .frame(width: 440, height: 520, alignment: .topLeading)
    }
}

private struct PermissionGuideHost: ViewModifier {
    @ObservedObject var guide: PermissionGuide

    func body(content: Content) -> some View {
        ZStack { // no `Group`: su `onDisappear` saltaría al cambiar de contenido
            if let kind = guide.active { PermissionGuideView(guide: guide, kind: kind) } else { content }
        }
        .background(HostWindowReader { guide.window = $0 })
        .onDisappear { guide.stop() } // se cerró Ajustes
    }
}

private struct HostWindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    final class Reader: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { found?(window) } }
    }
    func makeNSView(context: Context) -> Reader { let view = Reader(); view.found = found; return view }
    func updateNSView(_ view: Reader, context: Context) {}
}

extension View {
    /// Enganche de `SettingsView`: mientras se activa un permiso, Ajustes enseña solo los pasos.
    func permissionGuide(_ guide: PermissionGuide = .shared) -> some View { modifier(PermissionGuideHost(guide: guide)) }
}
