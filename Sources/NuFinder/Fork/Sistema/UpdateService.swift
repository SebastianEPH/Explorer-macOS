import AppKit
import SwiftUI

/// Actualizaciones desde las compilaciones del fork (GitHub Releases `build-N`).
/// La configuración vive en UserDefaults, fuera de la app, así que reemplazar
/// el paquete .app no la toca.
@MainActor
@Observable
final class UpdateService {
    static let shared = UpdateService()
    static let repository = "SebastianEPH/Explorer-macOS"

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case downloading
        case installing(String)
        /// Ya está puesta, pero algo impidió que Explorer se cerrara.
        case installed
        case failed(String)
    }

    /// La versión publicada que se va a instalar.
    struct Update: Equatable {
        let version: String
        let url: URL
        let size: Int64
    }

    var update: Update?
    var received: Int64 = 0
    /// El último fallo se arregla dando el permiso «Administración de apps».
    var needsPermission = false
    private var download: URLSessionDownloadTask?
    private var isCancelled = false

    var state: State = .idle
    private(set) var latestPublished = ""

    /// Número de compilación que el pipeline escribe en `FLBuildNumber` (0 si se compiló a mano).
    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "FLBuildNumber") as? String ?? "") ?? 0
    }

    /// Versión X.Y.Z que pone el pipeline; una compilación local no cuenta como publicada.
    var currentVersion: String {
        currentBuild > 0 ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") : "0"
    }

    /// La versión instalada, tal como se enseña a la persona.
    var installedLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return currentBuild > 0 ? version : String(localized: "\(version) (local build)")
    }

    var isWorking: Bool {
        switch state {
        case .checking, .downloading, .installing, .installed: true
        default: false
        }
    }

    /// Avance de la descarga; nil si no se sabe cuánto ocupa.
    nonisolated static func fraction(received: Int64, size: Int64) -> Double? {
        size > 0 ? min(1, Double(received) / Double(size)) : nil
    }

    /// Compara versiones número a número (1.0.10 > 1.0.9).
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func check() async {
        if isWorking { return }
        state = .checking
        update = nil; needsPermission = false
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed(String(localized: "No builds have been published yet."))
                return
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
            guard version.first?.isNumber == true,
                  let asset = release.assets.first(where: { $0.name.hasSuffix(".zip") }),
                  let url = URL(string: asset.browser_download_url) else {
                state = .failed(String(localized: "The latest release has no valid .zip file."))
                return
            }
            latestPublished = version
            guard Self.isNewer(version, than: currentVersion) else { state = .upToDate; return }
            update = Update(version: version, url: url, size: asset.size ?? 0)
            state = .available
        } catch {
            state = .failed(String(localized: "Could not reach GitHub: \(error.localizedDescription)"))
        }
    }

    func install() async {
        guard let update, !isWorking else { return }
        needsPermission = false; isCancelled = false; received = 0
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ExplorerUpdate-\(UUID().uuidString)")
        do {
            state = .downloading
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent("Explorer.zip")
            try await fetch(update.url, to: zip)

            state = .installing(String(localized: "Unpacking…"))
            let unpacked = work.appendingPathComponent("nueva")
            try await Task.detached { try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path]) }.value
            guard let newApp = try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw UpdateError(String(localized: "The .zip file does not contain the app."))
            }
            try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
            switch await Task.detached(operation: { UpdateInstaller.trust(newApp) }).value {
            case .trusted: break
            case .otherCertificate: guard confirmOtherCertificate() else { throw CancellationError() }
            case .rejected: throw UpdateError(String(localized: "The downloaded app is damaged or isn’t signed by the same author."))
            }

            while Self.isBusy() {
                state = .installing(String(localized: "Waiting for copies and archives to finish…"))
                try await Task.sleep(for: .milliseconds(500))
                if isCancelled { throw CancellationError() }
            }
            if isCancelled { throw CancellationError() }
            state = .installing(String(localized: "Installing and restarting…"))
            let app = UpdateInstaller.realLocation()
            let old = try UpdateInstaller.replace(app, with: newApp)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", UpdateInstaller.relaunchScript, "sh", "\(ProcessInfo.processInfo.processIdentifier)", app.path, old.path, work.path]
            try? process.run() // la nueva ya está puesta: como mucho habrá que abrirla a mano
            state = .installed
            // Con una hoja abierta macOS no deja que la app se cierre.
            for window in NSApp.windows { window.sheets.forEach { window.endSheet($0) } }
            try? await Task.sleep(for: .milliseconds(300))
            NSApp.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: work)
            if isCancelled || error is CancellationError { state = .available; return }
            needsPermission = error as? UpdateInstaller.Problem == .blockedByMacOS
            state = .failed(String(localized: "Could not install: \(error.localizedDescription)"))
        }
    }

    func cancel() { isCancelled = true; download?.cancel() }

    /// Descarga enseñando cuánto lleva (`URLSession.download(from:)` no lo dice).
    private func fetch(_ url: URL, to file: URL) async throws {
        defer { download = nil }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { temporary, response, error in
                do {
                    if let error { throw error }
                    if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                        throw UpdateError(String(localized: "The download failed (HTTP \(code))."))
                    }
                    guard let temporary else { throw URLError(.badServerResponse) }
                    try FileManager.default.moveItem(at: temporary, to: file) // al volver de aquí, macOS lo borra
                    done.resume()
                } catch { done.resume(throwing: error) }
            }
            download = task
            task.resume()
            Task { @MainActor [weak self] in
                while task.state == .running {
                    self?.received = task.countOfBytesReceived
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    /// Hay copias, movimientos o comprimidos en marcha: cerrarse ahora los dejaría a medias.
    private static func isBusy() -> Bool {
        NSApp.windows.contains { window in
            KeyWindowFocus.shared.operations(for: window)?.operations.contains { $0.finishedAt == nil } == true
                || KeyWindowFocus.shared.browser(for: window)?.archiveJobs.isEmpty == false
        }
    }

    private func confirmOtherCertificate() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "macOS will ask for the permissions again")
        alert.informativeText = String(localized: "The Explorer on this Mac has a different signature from the published one (it was compiled here or is very old). You can install the update; afterwards, grant the permissions again in Settings → System → Permissions.")
        alert.addButton(withTitle: String(localized: "Install and Restart"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runCentered() == .alertFirstButtonReturn
    }

    /// Menú Ayuda → «Buscar actualizaciones…».
    func checkFromMenu() async {
        UpdateWindow.show()
        await check()
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError(String(localized: "\(tool) failed (\(process.terminationStatus)).")) }
    }

    private struct Release: Decodable {
        let tag_name: String
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
        }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}

struct UpdatesSection: View {
    var body: some View {
        Section("Updates") {
            UpdateStatusView()
            Text("Downloads the latest build from github.com/\(UpdateService.repository). Your settings are kept.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// La misma ficha en Ajustes → Actualizaciones y en la ventana del menú Ayuda: qué versión hay, cuál viene y cómo va.
struct UpdateStatusView: View {
    private let updates = UpdateService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Installed version").foregroundStyle(.secondary)
                    Text(verbatim: updates.installedLabel).fontWeight(.semibold)
                }
                if let update = updates.update {
                    GridRow {
                        Text("New version").foregroundStyle(.secondary)
                        Text(verbatim: update.version).fontWeight(.semibold).foregroundStyle(.tint)
                    }
                }
            }
            .monospacedDigit()
            status
            HStack { Spacer(); buttons }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var status: some View {
        switch updates.state {
        case .idle: EmptyView()
        case .checking: step(String(localized: "Checking for updates…"))
        case .upToDate: Label("You have the latest version", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .available:
            Text("Explorer will download it, replace itself and restart. Your settings are kept.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .downloading:
            let size = updates.update?.size ?? 0, fraction = UpdateService.fraction(received: updates.received, size: size)
            VStack(alignment: .leading, spacing: 5) {
                if let fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
                HStack {
                    Text("Downloading…")
                    Text(verbatim: updates.received.formatted(.byteCount(style: .file)) + (size > 0 ? " / " + size.formatted(.byteCount(style: .file)) : ""))
                    Spacer()
                    if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))) }
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
        case .installing(let text): step(text)
        case .installed:
            Label("The new version is installed. If Explorer doesn’t restart by itself, quit it with ⌘Q and open it again.", systemImage: "checkmark.circle.fill")
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private func step(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ProgressView().progressViewStyle(.linear)
            Text(verbatim: text).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updates.state {
        case .checking, .installed: EmptyView()
        case .downloading, .installing: Button("Cancel") { updates.cancel() }
        case .available: Button("Install and Restart") { Task { await updates.install() } }.keyboardShortcut(.defaultAction)
        case .idle, .upToDate: Button("Check for Updates") { Task { await updates.check() } }
        case .failed:
            if updates.needsPermission { Button("Open System Settings") { PermissionsService.open(.appManagement) } }
            if updates.update != nil {
                Button("Download by Hand") { NSWorkspace.shared.open(URL(string: "https://github.com/\(UpdateService.repository)/releases/latest")!) }
                Button("Try Again") { Task { await updates.install() } }.keyboardShortcut(.defaultAction)
            } else {
                Button("Try Again") { Task { await updates.check() } }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Ventana de «Buscar actualizaciones…». Antes eran avisos sueltos: al aceptar no se veía nada más, ni siquiera los errores.
@MainActor
enum UpdateWindow {
    private static var window: NSWindow?

    static func show() {
        let window = window ?? make()
        self.window = window
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func make() -> NSWindow {
        let content = HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            UpdateStatusView()
        }
        .padding(20).frame(width: 560)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 170), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Explorer Update")
        window.identifier = NSUserInterfaceItemIdentifier("explorer.update")
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        window.contentViewController = host
        return window
    }
}

/// Menú Ayuda: versión instalada, «Acerca de Explorer» y buscar actualizaciones.
struct HelpVersionItems: View {
    private let updates = UpdateService.shared

    var body: some View {
        Divider()
        Text(updates.currentBuild > 0
             ? "Explorer \(updates.currentVersion) (build \(updates.currentBuild))"
             : "Explorer (local build)")
        Button("Check for Updates…") { Task { await updates.checkFromMenu() } }
        Button("About Explorer") { AboutPanel.show() }
    }
}

@MainActor
enum AboutPanel {
    static func show() {
        let updates = UpdateService.shared
        let credits = NSAttributedString(
            string: String(localized: "Based on an open-source project by KopitarFan (MIT license)."),
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Explorer",
            .applicationVersion: updates.currentBuild > 0 ? updates.currentVersion : String(localized: "local"),
            .version: updates.currentBuild > 0 ? String(localized: "build \(updates.currentBuild)") : "",
            .credits: credits
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}
