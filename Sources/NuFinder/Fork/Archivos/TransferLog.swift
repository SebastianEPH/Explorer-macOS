import SwiftUI

/// Fork: registro de lo que va copiando o moviendo cada operación, y aviso para volver a abrir la
/// ventana de operaciones: al pulsar «Listo» la copia seguía, pero no quedaba nada para verla.
final class TransferLog: @unchecked Sendable {
    static let limit = 1000
    private let lock = NSLock()
    private var stored: [String] = []
    private var total = 0
    private var active = ""
    private var root = ""

    /// Carpeta de origen: en el registro las rutas se ven a partir de ella.
    func setRoot(_ url: URL) { lock.lock(); root = Self.plain(url) + "/"; lock.unlock() }

    /// `/var` y `/private/var` son lo mismo.
    private static func plain(_ url: URL) -> String {
        url.path.hasPrefix("/private/") ? String(url.path.dropFirst(8)) : url.path
    }

    private func name(_ url: URL) -> String {
        let path = Self.plain(url)
        return !root.isEmpty && path.hasPrefix(root) ? String(path.dropFirst(root.count)) : url.lastPathComponent
    }

    func started(_ url: URL) { lock.lock(); active = name(url); lock.unlock() }

    func finished(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        stored.append(name(url))
        total += 1
        active = ""
        if stored.count > Self.limit + 200 { stored.removeFirst(stored.count - Self.limit) } // solo lo último
    }

    /// Lo último terminado (con su número), cuántos van y el archivo en curso.
    var snapshot: (lines: [(number: Int, name: String)], total: Int, active: String) {
        lock.lock(); defer { lock.unlock() }
        let first = total - stored.count + 1
        return (stored.enumerated().map { (first + $0.offset, $0.element) }, total, active)
    }
}

enum TransferLogSettings {
    /// Apagados = original. Ajustes → Archivos → Abrir y borrar.
    static let logKey = "operations.showsLog"
    static let badgeKey = "operations.showsBadge"

    /// Lo que enseña el aviso: lo que está en marcha o falló. `nil` = nada que avisar.
    static func badge(_ operations: [FileOperation]) -> (running: Int, failed: Int, fraction: Double?, isMove: Bool)? {
        let running = operations.filter { $0.finishedAt == nil }
        let failed = operations.filter { $0.error != nil }.count
        guard !running.isEmpty || failed > 0 else { return nil }
        let total = running.reduce(Int64(0)) { $0 + $1.totalBytes }
        let done = running.reduce(Int64(0)) { $0 + $1.completedBytes }
        return (running.count, failed, total > 0 ? min(1, Double(done) / Double(total)) : nil,
                !running.isEmpty && running.allSatisfy(\.isMove))
    }
}

/// Registro desplegable de una operación.
struct OperationLogView: View {
    let log: TransferLog
    let isRunning: Bool
    @State var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { isOpen.toggle() } label: {
                Label(isOpen ? LocalizedStringKey("Hide Log") : LocalizedStringKey("Show Log"),
                      systemImage: isOpen ? "chevron.down" : "chevron.right")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            if isOpen {
                // Se lee cada 0,3 s solo mientras está abierto: avisar por cada archivo trabaría la ventana.
                TimelineView(.periodic(from: .now, by: isRunning ? 0.3 : 60)) { _ in list }
            }
        }
    }

    private var list: some View {
        let data = log.snapshot
        return VStack(alignment: .leading, spacing: 3) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(data.lines, id: \.number) { line in
                            row("checkmark", line.name, .green).id(line.number)
                        }
                        if isRunning && !data.active.isEmpty {
                            row("arrow.right", data.active, .accentColor).id(0)
                        }
                    }
                    .padding(6)
                    .textSelection(.enabled)
                }
                .frame(height: 120)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .onAppear { scroll(proxy, data.lines.last?.number, data.active) }
                .onChange(of: "\(data.total) \(data.active)") { _, _ in scroll(proxy, data.lines.last?.number, data.active) }
            }
            Text("\(data.total) files done").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, _ last: Int?, _ active: String) {
        if isRunning && !active.isEmpty { proxy.scrollTo(0, anchor: .bottom) }
        else if let last { proxy.scrollTo(last, anchor: .bottom) }
    }

    private func row(_ symbol: String, _ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 12)
            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Aviso en la barra de estado mientras la ventana de operaciones está oculta.
/// Vista aparte para que el progreso solo la redibuje a ella, no toda la barra.
struct OperationsBadge: View {
    @EnvironmentObject private var operations: FileOperationManager
    @AppStorage(TransferLogSettings.badgeKey) private var enabled = false

    var body: some View {
        if enabled, !operations.showsDetails, let badge = TransferLogSettings.badge(operations.operations) {
            OperationsBadgeContent(running: badge.running, failed: badge.failed, fraction: badge.fraction, isMove: badge.isMove) {
                operations.showsDetails = true
            }
        }
    }
}

struct OperationsBadgeContent: View {
    let running: Int
    let failed: Int
    let fraction: Double?
    let isMove: Bool
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            HStack(spacing: 6) {
                if failed > 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if running > 0 {
                    if let fraction { ProgressView(value: fraction).frame(width: 70) } else { ProgressView().controlSize(.mini) }
                    Text(isMove ? LocalizedStringKey("Moving") : LocalizedStringKey("Copying"))
                    if running > 1 { Text(verbatim: "(\(running))") }
                    if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                } else {
                    Text("Failed")
                }
            }
            .font(.caption)
        }
        .buttonStyle(HoverPressButtonStyle(padding: 3))
        .help(Text("Show File Operations"))
        .padding(.trailing, 8)
    }
}

/// Las dos opciones en Ajustes, con vista previa.
struct TransferLogToggles: View {
    @AppStorage(TransferLogSettings.logKey) private var showsLog = false
    @AppStorage(TransferLogSettings.badgeKey) private var showsBadge = false

    var body: some View {
        Toggle(isOn: $showsLog) {
            Label("Log of copied files", systemImage: "list.bullet.rectangle")
            Text("Each copy or move can show the files it has already done and the one in progress.")
        }
        Toggle(isOn: $showsBadge) {
            Label("Reopen hidden copies from the bottom bar", systemImage: "rectangle.bottomthird.inset.filled")
            Text("After “Hide”, the progress stays at the bottom of the window; click it to see the copy again.")
        }
        SettingsPreviewBox(title: "Preview") {
            VStack(alignment: .leading, spacing: 6) {
                if showsLog {
                    ForEach(["Fotos/playa.jpg", "Fotos/cena.jpg"], id: \.self) { name in
                        Label { Text(verbatim: name) } icon: { Image(systemName: "checkmark").foregroundStyle(.green) }
                    }
                    Label { Text(verbatim: "Fotos/video.mp4") } icon: { Image(systemName: "arrow.right").foregroundStyle(Color.accentColor) }
                }
                if showsBadge {
                    OperationsBadgeContent(running: 1, failed: 0, fraction: 0.45, isMove: false) {}
                }
                if !showsLog && !showsBadge { Text("Done").foregroundStyle(.secondary) }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}
