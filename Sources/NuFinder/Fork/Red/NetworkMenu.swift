import AppKit
import NetFS
import SwiftUI

/// Menú «Red»: un submenú por protocolo con tus conexiones (clic = conectar), añadir una,
/// el estado de tu servidor y el acceso a su página de Ajustes.
struct NetworkMenu: Commands {
    static let title = "Network"
    @AppStorage(NetworkSettings.showsMenuKey) private var shows = true
    @ObservedObject private var store = NetworkStore.shared
    @ObservedObject private var ftp = FTPServerController.shared
    @ObservedObject private var smb = SMBServerController.shared
    let currentFolder: () -> URL?

    @ViewBuilder private func section(_ kind: SavedServer.Kind) -> some View {
        let mine = store.config.servers.filter { $0.kind == kind && !$0.host.isEmpty }
        Section(kind == .ftp ? "My FTP Connections" : "My SMB Connections") {
            ForEach(mine) { saved in
                Button(saved.title) {
                    Task {
                        if let error = await NetworkConnector.connect(saved, password: FTPSecrets.password(for: saved.id) ?? "", remember: true) {
                            KeyWindowFocus.shared.windowBrowser?.errorMessage = error
                        }
                    }
                }
            }
            if mine.isEmpty { Text("None yet") }
            Button(kind == .ftp ? "Add FTP Connection…" : "Add SMB Connection…") { NetworkSettingsPages.open(kind, add: true) }
        }
        Section(kind == .ftp ? "My FTP Server" : "My SMB Server") {
            if kind == .ftp {
                Text(ftp.isRunning ? "On: \(ftp.addresses.first ?? "")" : "Stopped")
                Button(ftp.isRunning ? "Stop" : "Start") { store.config.share.enabled.toggle() }
            } else {
                Text(smb.running ? "On: \(smb.shares.count) shared folders" : "Stopped")
            }
        }
        Divider()
        Button(kind == .ftp ? "FTP Settings…" : "SMB Settings…") { NetworkSettingsPages.open(kind) }
    }

    var body: some Commands {
        if shows {
            CommandMenu(LocalizedStringKey(NetworkMenu.title)) {
                Menu("FTP") { section(.ftp) }
                Menu("SMB (Windows, NAS, Mac)") { section(.smb) }
            }
        }
    }
}

/// Ajustes → Red → General: el menú y dónde se guarda.
struct NetworkSettingsSection: View {
    @AppStorage(NetworkSettings.showsMenuKey) private var shows = true
    @ObservedObject private var store = NetworkStore.shared

    var body: some View {
        Section {
            SettingsPreviewBox(title: "Preview: the “Network” menu") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("FTP  ›  My FTP Connections · My FTP Server")
                    Text("SMB (Windows, NAS, Mac)  ›  My SMB Connections · My SMB Server")
                }
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .opacity(shows ? 1 : 0.3)
            }
            Toggle(isOn: $shows) {
                Label("“Network” menu in the menu bar", systemImage: "menubar.rectangle")
                Text("Your connections and your server for each protocol, one click away.")
            }
        }
        Section("Where it’s saved") {
            LabeledContent {
                Button("Show in Explorer") { WindowService.open(at: store.file.deletingLastPathComponent()) }
            } label: {
                Label(store.file.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), systemImage: "doc.text")
                Text("Saved servers and the shared folder, as readable text you can copy or back up. Passwords are kept encrypted in another file next to it, never in this one.")
            }
        }
    }
}

/// Una línea: quién puede llegar (solo tu red). Sin avisos que no piden hacer nada (el usuario quitó el del cortafuegos).
struct NetworkExposureNote: View {
    let port: UInt16
    var body: some View {
        Label("Only devices on your Wi‑Fi or network can connect, not the internet.", systemImage: "wifi")
            .font(.caption).foregroundStyle(.secondary)
    }
}
