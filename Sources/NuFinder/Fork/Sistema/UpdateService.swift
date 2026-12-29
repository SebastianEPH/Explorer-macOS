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
        case available(version: String, url: URL)
        case installing(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var latestPublished = ""

    /// Número de compilación que el pipeline escribe en `FLBuildNumber` (0 si se compiló a mano).
    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "FLBuildNumber") as? String ?? "") ?? 0
    }

    /// Versión X.Y.Z que pone el pipeline; una compilación local no cuenta como publicada.
    var currentVersion: String {
        currentBuild > 0 ? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") : "0"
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
        state = .checking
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
            state = Self.isNewer(version, than: currentVersion) ? .available(version: version, url: url) : .upToDate
        } catch {
            state = .failed(String(localized: "Could not reach GitHub: \(error.localizedDescription)"))
        }
    }

    func install(from url: URL) async {
        do {
            state = .installing(String(localized: "Downloading…"))
            let (zip, response) = try await URLSession.shared.download(from: url)
            if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                throw UpdateError(String(localized: "The download failed (HTTP \(code))."))
            }
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("ExplorerUpdate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

            state = .installing(String(localized: "Unpacking…"))
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
            guard let newApp = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
                throw UpdateError(String(localized: "The .zip file does not contain the app."))
            }
            guard UpdateInstaller.isTrusted(newApp) else {
                if UpdateInstaller.isSignedOnThisMac() {
                    throw UpdateError(String(localized: "This Explorer was compiled on this Mac and signed with its own certificate. Update it from the project (Scripts/install_local.sh): with the downloaded one, macOS would forget your permissions."))
                }
                throw UpdateError(String(localized: "The downloaded app is damaged or isn’t signed by the same author."))
            }

            // Un script espera a que esta app se cierre, cambia el paquete y la vuelve a abrir.
            state = .installing(String(localized: "Installing and restarting…"))
            // Si la app cambió de nombre (p. ej. Freeloader.app → Explorer.app), se borra la vieja.
            let current = Bundle.main.bundleURL
            let target = current.deletingLastPathComponent().appendingPathComponent(newApp.lastPathComponent)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", UpdateInstaller.script, "sh", newApp.path, target.path, work.path, current.path,
                                 "\(ProcessInfo.processInfo.processIdentifier)"]
            try process.run()
            NSApp.terminate(nil)
        } catch {
            state = .failed(String(localized: "Could not install: \(error.localizedDescription)"))
        }
    }

    /// Menú Ayuda → «Buscar actualizaciones…»: consulta y pregunta con una alerta.
    func checkFromMenu() async {
        await check()
        let alert = NSAlert()
        switch state {
        case .available(let version, let url):
            alert.messageText = String(localized: "Version \(version) is available")
            alert.informativeText = String(localized: "Explorer will download it, replace itself and restart. Your settings are kept.")
            alert.addButton(withTitle: String(localized: "Install and Restart"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            if alert.runCentered() == .alertFirstButtonReturn { await install(from: url) }
        case .upToDate:
            alert.messageText = String(localized: "You have the latest version")
            alert.informativeText = String(localized: "Installed version: \(currentVersion)") + "\n"
                + String(localized: "Latest published version: \(latestPublished)")
            alert.runCentered()
        case .failed(let message):
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Could not check for updates")
            alert.informativeText = message
            alert.runCentered()
        default:
            break
        }
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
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
        }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}

struct UpdatesSection: View {
    @State private var updates = UpdateService.shared

    var body: some View {
        Section("Updates") {
            LabeledContent("Installed version", value: updates.currentBuild > 0 ? updates.currentVersion : String(localized: "local"))
            HStack {
                switch updates.state {
                case .available(let version, let url):
                    Text("Version \(version) is available")
                    Spacer()
                    Button("Install and Restart") { Task { await updates.install(from: url) } }
                case .installing(let step):
                    ProgressView().controlSize(.small)
                    Text(step)
                default:
                    Button("Check for Updates") { Task { await updates.check() } }
                        .disabled(updates.state == .checking)
                    if updates.state == .checking { ProgressView().controlSize(.small) }
                    if updates.state == .upToDate { Text("You have the latest version").foregroundStyle(.secondary) }
                }
            }
            if case .failed(let message) = updates.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            Text("Downloads the latest build from github.com/\(UpdateService.repository). Your settings are kept.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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
