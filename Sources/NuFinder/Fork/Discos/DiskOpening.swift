import SwiftUI

/// Fork: entrar a un disco externo sin congelar la ventana. Un disco dormido tarda un par de segundos
/// en contestar y la primera lectura se hacía en el hilo principal: Explorer se quedaba colgado hasta
/// entonces. Ahora la ventana responde al instante con «Abriendo…», el disco se despierta en segundo
/// plano y después se entra. `volumes.openWithSpinner`; apagado = original.
@MainActor
final class DiskOpening: ObservableObject {
    static let key = "volumes.openWithSpinner"

    @Published private(set) var url: URL?
    private(set) var tab: UUID?
    private var generation = 0
    private var ready: URL?

    /// Despierta el disco (fuera del hilo principal). Las pruebas lo sustituyen.
    nonisolated(unsafe) static var wake: @Sendable (URL) -> Void = { url in
        _ = FileManager.default.fileExists(atPath: url.path)
        _ = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeAvailableCapacityKey])
        _ = WindowsFolderViews.sampleExtensions(url)
    }

    private static let perWindow = NSMapTable<BrowserModel, DiskOpening>.weakToStrongObjects()

    static func of(_ browser: BrowserModel) -> DiskOpening {
        if let found = perWindow.object(forKey: browser) { return found }
        let made = DiskOpening()
        perWindow.setObject(made, forKey: browser)
        return made
    }

    /// «/Volumes/X» de una ruta, mirando solo el texto: tocar el disco es justo lo que se evita.
    nonisolated static func volume(of path: String) -> String? {
        let parts = path.split(separator: "/")
        return parts.count >= 2 && parts[0] == "Volumes" ? String(parts[1]) : nil
    }

    /// Enganche al principio de `navigate`: `true` = se entrará cuando el disco conteste.
    static func hold(_ target: URL, in browser: BrowserModel, addingHistory: Bool,
                     defaults: UserDefaults = .standard) -> Bool {
        let state = of(browser)
        if state.ready == target { return false }
        state.generation += 1 // ir a otro sitio cancela la espera anterior
        state.url = nil
        guard defaults.bool(forKey: key), let disk = volume(of: target.path),
              disk != volume(of: browser.currentURL.path) else { return false }
        let generation = state.generation, from = browser.currentURL, tab = browser.activeTabID, wake = wake
        state.tab = tab
        state.url = target
        Task { [weak browser] in
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async { wake(target); done.resume() }
            }
            guard let browser, state.generation == generation else { return }
            state.url = nil
            guard browser.currentURL == from, browser.activeTabID == tab else { return } // cambió de pestaña
            state.ready = target
            browser.navigate(to: target, addingHistory: addingHistory)
            state.ready = nil
        }
        return true
    }
}

private struct DiskOpeningOverlay: View {
    @ObservedObject var state: DiskOpening
    @ObservedObject var browser: BrowserModel
    @State private var shows = false

    var body: some View {
        ZStack {
            if let url = state.url, state.tab == browser.activeTabID {
                if shows { // un disco despierto contesta enseguida: sin parpadeo
                    Rectangle().fill(.background)
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Opening “\(url.lastPathComponent)”…").foregroundStyle(.secondary)
                    }
                }
                Color.clear.task(id: url) {
                    try? await Task.sleep(for: .milliseconds(150))
                    if !Task.isCancelled { shows = true }
                }
                .onDisappear { shows = false }
            }
        }
    }
}

extension View {
    func diskOpeningOverlay(_ browser: BrowserModel) -> some View {
        overlay { DiskOpeningOverlay(state: DiskOpening.of(browser), browser: browser) }
    }
}

struct DiskOpeningToggle: View {
    @AppStorage(DiskOpening.key) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Don’t freeze while a disk wakes up", systemImage: "externaldrive.badge.timemachine")
            Text("Entering a disk answers at once and shows “Opening…” until the disk replies.")
        }
        SettingsPreviewBox(title: "Preview: entering a sleeping disk") {
            VStack(spacing: 8) {
                if on { ProgressView().controlSize(.small); Text("Opening “\("HDD 1TB")”…") }
                else { Image(systemName: "hourglass"); Text("The window doesn’t respond until the disk does.") }
            }
            .font(.caption)
            .frame(maxWidth: .infinity)
            .padding(10)
        }
    }
}
