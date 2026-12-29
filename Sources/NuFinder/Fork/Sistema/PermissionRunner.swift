import AppKit
import ApplicationServices
import SwiftUI

/// Fork: «Solicitar todos». Recorre los permisos que faltan, uno por uno, abriendo la ventana de cada uno y
/// pasando al siguiente cuando se responde. macOS no deja concederlos desde la app: responde la persona.
@MainActor
final class PermissionRunner: ObservableObject {
    enum Step: Hashable { case permission(PermissionKind), administrator }

    /// Lo que toca macOS, sustituible en las pruebas.
    struct System: Sendable {
        var isGranted: @Sendable (Step) -> Bool = { step in
            switch step {
            case .administrator: AdminAuthorization.isRemembered
            case .permission(let kind):
                PermissionsService.state(of: kind) == .granted || PermissionsService.isGrantedForNewProcesses(kind)
            }
        }
        /// iTerm sin instalar no tiene nada que conceder.
        var applies: @Sendable (Step) -> Bool = { step in
            step != .permission(.iTerm) || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") != nil
        }
        /// Los que tienen aviso: vuelve cuando la persona responde.
        var ask: @Sendable (Step) -> Void = { step in
            switch step {
            case .administrator: _ = AdminAuthorization.rememberNow()
            case .permission(let kind): _ = PermissionsService.ask(kind)
            }
        }
        /// Los que se activan en Configuración del Sistema: la abre (y no espera).
        var open: @Sendable (PermissionKind) -> Void = { PermissionRunner.openByHand($0) }
        var interval: Duration = .seconds(1)
    }

    static let shared = PermissionRunner()
    /// «Acceso completo al disco» va el último: para aplicarlo, macOS cierra Explorer.
    nonisolated static let order: [Step] = [.folders, .volumes, .localNetwork, .finder, .systemEvents, .iTerm]
        .map(Step.permission) + [.administrator] + [.accessibility, .appManagement, .fullDisk].map(Step.permission)

    @Published private(set) var current: Step?
    @Published private(set) var position = 0
    @Published private(set) var total = 0
    /// Lo que faltaba al empezar, en orden, y cómo quedó cada uno (sin respuesta aún = no está).
    @Published private(set) var queue: [Step] = []
    @Published private(set) var results: [Step: Bool] = [:]
    /// Lo que falta ahora mismo; nil = todavía sin comprobar.
    @Published private(set) var missing: [Step]?
    private let system: System
    private var task: Task<Void, Never>?
    private var skipped = false

    init(system: System = System()) { self.system = system }

    private nonisolated static func pending(_ system: System) -> [Step] {
        order.filter { system.applies($0) && !system.isGranted($0) }
    }

    /// Mira qué falta, sin preguntar nada.
    func check() {
        guard current == nil else { return }
        let system = system
        Task { [weak self] in
            let pending = await Task.detached { Self.pending(system) }.value
            self?.missing = pending
        }
    }

    func start() {
        guard current == nil, task == nil else { return }
        let system = system
        results = [:]
        task = Task { [weak self] in
            let pending = await Task.detached { Self.pending(system) }.value
            self?.queue = pending; self?.total = pending.count; self?.missing = pending
            for (index, step) in pending.enumerated() {
                guard let self, !Task.isCancelled else { return }
                // Uno anterior puede haber cubierto este (p. ej. acceso completo al disco): se omite.
                if await Task.detached(operation: { system.isGranted(step) }).value { self.results[step] = true; continue }
                self.position = index + 1; self.current = step; self.skipped = false
                if case .permission(let kind) = step, kind.needsGuide {
                    await Task.detached { system.open(kind) }.value
                    while !Task.isCancelled, !self.skipped, await !Task.detached(operation: { system.isGranted(step) }).value {
                        try? await Task.sleep(for: system.interval)
                    }
                } else {
                    await Task.detached { system.ask(step) }.value
                }
                guard !Task.isCancelled else { return }
                self.results[step] = await Task.detached { system.isGranted(step) }.value
            }
            guard !Task.isCancelled else { return }
            PermissionReopener.disarm()
            let left = await Task.detached { Self.pending(system) }.value
            self?.missing = left; self?.current = nil; self?.task = nil
        }
    }

    func skip() { skipped = true }
    func stop() { task?.cancel(); task = nil; current = nil; PermissionReopener.disarm(); check() }

    func openAgain() {
        if case .permission(let kind) = current { let system = system; Task.detached { system.open(kind) } }
    }

    /// Abre lo que toca para activar un permiso que no tiene aviso propio.
    nonisolated static func openByHand(_ kind: PermissionKind) {
        PermissionsService.reset(kind) // la respuesta dada a una versión anterior ya no vale y confunde
        PermissionReopener.arm(kind) // si macOS cierra Explorer, se vuelve a abrir en Permisos
        if kind == .accessibility { // este sí tiene ventana del sistema
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        } else {
            PermissionsService.open(kind)
        }
    }
}

/// Ajustes → Sistema → Permisos: el botón y, mientras recorre, en cuál va.
struct PermissionRunnerSection: View {
    static let guideKey = "permissions.showsSteps"
    @ObservedObject private var runner = PermissionRunner.shared
    @AppStorage(PermissionRunnerSection.guideKey) private var showsSteps = false

    var body: some View {
        Section {
            ForEach(Array(runner.queue.enumerated()), id: \.offset) { _, step in row(step) }
            if let step = runner.current {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Permission \(runner.position) of \(runner.total)").font(.headline)
                    if case .permission(let kind) = step, kind == .fullDisk || kind == .appManagement {
                        Text("In “\(SystemSettingsNames.app)”, open that list and turn on Explorer (press + if it isn’t there).")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Answer the macOS window.").foregroundStyle(.secondary)
                    }
                    HStack {
                        if case .permission(let kind) = step, kind.needsGuide {
                            Button("Open Again") { runner.openAgain() }
                            Button("Skip") { runner.skip() }
                        }
                        Button("Stop") { runner.stop() }
                    }
                }
            } else if runner.missing?.isEmpty == true {
                Label("You have every permission.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let missing = runner.missing {
                Text("Missing: \(missing.count)").font(.headline)
                if runner.queue.isEmpty { ForEach(Array(missing.enumerated()), id: \.offset) { _, step in row(step) } }
                Button("Request All") { runner.start() }.buttonStyle(.borderedProminent)
                Text("Only what is missing is requested, one after another.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            Toggle("Show the steps inside Explorer for permissions without a window", isOn: $showsSteps)
            Text("Off: Request opens System Settings directly.").font(.caption).foregroundStyle(.secondary)
        } header: { Text("All at once") }
        .onAppear { runner.check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in runner.check() }
    }

    private func row(_ step: PermissionRunner.Step) -> some View {
        let result = runner.results[step]
        return HStack {
            Image(systemName: result == true ? "checkmark.circle.fill" : result == false ? "xmark.circle.fill"
                  : runner.current == step ? "arrow.right.circle.fill" : "circle")
                .foregroundStyle(result == true ? Color.green : result == false ? Color.orange
                                 : runner.current == step ? Color.accentColor : Color.secondary)
            if case .permission(let kind) = step {
                if let name = kind.systemName { Text(verbatim: name) } else { Text(kind.title) }
            } else {
                Text("Administrator")
            }
            Spacer()
            if let result { Text(result ? "Granted." : "Not granted").foregroundStyle(result ? Color.green : Color.orange) }
            else if runner.current == step { Text("Waiting…").foregroundStyle(.secondary) }
        }
    }
}
