import SwiftUI

/// Fork: progreso al descomprimir y comprimir. El original enseñaba una ruedita sin porcentaje ni «Cancelar» y, como la
/// carpeta de destino aparece en el primer segundo, un .rar de 5 GB (un minuto) parecía terminado y atascado.
/// Con `archive.showsProgress` (apagado = original): barra, tamaño, tiempo que falta, «Cancelar» y «Continuar en
/// segundo plano» (sigue en la barra de estado). Se enganchan `BrowserModel` (una línea al empezar cada trabajo) y
/// `ProcessOutput` (para poder cortar el programa que descomprime).
final class ArchiveJob: ObservableObject, Identifiable, @unchecked Sendable {
    static let key = "archive.showsProgress"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// El trabajo al que pertenece el programa que se va a lanzar.
    @TaskLocal static var current: ArchiveJob?

    let extracting: Bool
    @MainActor @Published var name = ""
    @MainActor @Published var step = (number: 1, of: 1)
    @MainActor @Published var done: Int64 = 0
    /// Bytes que ocupará todo; nil = no se sabe (aún, o nunca: un .gz no lo dice).
    @MainActor @Published var total: Int64?
    /// La ventana se ve; apagado = en segundo plano, en la barra de estado.
    @MainActor @Published var isShown = false
    /// La persona eligió «Continuar en segundo plano»: al terminar no se le cambia la selección.
    @MainActor var inBackground = false
    @MainActor private(set) var started = Date()

    init(extracting: Bool) { self.extracting = extracting }

    @MainActor func begin(_ name: String, number: Int, of count: Int) {
        self.name = name; step = (number, count); done = 0; total = nil; started = Date()
    }

    @MainActor var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(done) / Double(total))
    }

    /// Segundos que faltan al ritmo que lleva; nil hasta que haya de dónde calcularlo.
    @MainActor func remaining(now: Date = Date()) -> TimeInterval? {
        let elapsed = now.timeIntervalSince(started)
        guard let fraction, fraction > 0.02, fraction < 1, elapsed > 2 else { return nil }
        return elapsed / fraction * (1 - fraction)
    }

    // MARK: cancelar

    private let lock = NSLock()
    private var processes: [Process] = []
    private var cancelled = false

    var wasCancelled: Bool { lock.withLock { cancelled } }

    /// Corta los programas en marcha. Lo que estaba a medias lo borra quien lo empezó (`ArchiveService`).
    func cancel() {
        let running = lock.withLock { cancelled = true; return processes }
        running.filter(\.isRunning).forEach { $0.terminate() }
    }

    /// Lanza el programa, salvo que ya se haya cancelado.
    func launch(_ process: Process) throws {
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
            processes.append(process)
        }
    }

    func finished(_ process: Process) throws {
        try lock.withLock {
            processes.removeAll { $0 === process }
            if cancelled { throw CancellationError() }
        }
    }
}

// MARK: - Tamaños

enum ArchiveSize {
    /// Lo que ocupará descomprimido, según el índice del archivo; nil si no lo dice.
    nonisolated static func uncompressed(_ archive: URL) -> Int64? {
        let zip = archive.pathExtension.lowercased() == "zip"
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: zip ? "/usr/bin/zipinfo" : "/usr/bin/tar")
        process.arguments = zip ? ["-t", archive.path] : ["-tvf", archive.path]
        process.standardOutput = output; process.standardError = errors
        guard let result = try? ProcessOutput.run(process, output: output, errors: errors), process.terminationStatus == 0 else { return nil }
        let text = String(decoding: result.output, as: UTF8.self)
        return zip ? zipTotal(text) : tarTotal(text)
    }

    /// «3 files, 5396809169 bytes uncompressed, 2378700541 bytes compressed:  55.9%»
    nonisolated static func zipTotal(_ text: String) -> Int64? {
        guard let range = text.range(of: #"\d+(?= bytes uncompressed)"#, options: .regularExpression) else { return nil }
        return Int64(text[range])
    }

    /// Suma la quinta columna de «-rw-r--r--  0 0  0  67519 Jun 29 14:24 nombre».
    nonisolated static func tarTotal(_ text: String) -> Int64? {
        var total: Int64 = 0
        for line in text.split(separator: "\n") {
            let columns = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            if columns.count > 4, let size = Int64(columns[4]) { total += size }
        }
        return total > 0 ? total : nil
    }

    /// Lo que ya hay escrito en la carpeta.
    nonisolated static func written(in folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL { total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return total
    }
}

// MARK: - Trabajos

@MainActor
enum ArchiveWork {
    /// Hasta que pase este rato no sale la ventana: con un zip pequeño solo parpadeaba.
    static let delay: Duration = .milliseconds(300)

    /// Enganche de «Extraer aquí». `false` = apagado: sigue el original.
    static func extract(_ archives: [URL], in browser: BrowserModel) -> Bool {
        let mode = ArchiveConflict.mode()
        guard ArchiveJob.isOn || mode != .keepBoth else { return false }
        let folder = browser.currentURL
        let steps = ArchiveConflict.plan(archives, in: folder, mode: mode, ask: ArchiveConflict.ask)
        guard !steps.isEmpty else { return true }
        let job = start(ArchiveJob(extracting: true), in: browser)
        Task {
            var created: [URL] = [], overwritten: [URL] = [], problem: String?
            for (index, (archive, existing)) in steps.map({ ($0.archive, $0.existing) }).enumerated() where problem == nil && !job.wasCancelled {
                job.begin(archive.lastPathComponent, number: index + 1, of: steps.count)
                let destination = existing != nil ? folder.appendingPathComponent(".explorer-extract-\(UUID().uuidString)", isDirectory: true) : FileOperationManager.uniqueDestination(for: folder.appendingPathComponent(ArchiveFormats.folderName(for: archive)), in: folder)
                let watcher = watch(archive, destination, job)
                do {
                    try await Task.detached {
                        defer { if existing != nil { try? FileManager.default.removeItem(at: destination) } }
                        try ArchiveJob.$current.withValue(job) { try ArchiveService.extract(archive, to: destination) }
                        if let existing { try ArchiveConflict.overwrite(existing, with: destination) }
                    }.value
                    if let existing { overwritten.append(existing) } else { created.append(destination) }
                } catch {
                    if !job.wasCancelled { problem = String(localized: "Couldn’t extract “\(archive.lastPathComponent)”: \(error.localizedDescription)") }
                }
                watcher.cancel()
            }
            // Los que ya salieron enteros se quedan, aunque otro falle o se cancele.
            finish(job, created: created, overwritten: overwritten, problem: problem, folder: folder, in: browser)
        }
        return true
    }

    /// Enganche de «Comprimir en ZIP».
    static func compress(_ sources: [URL], to destination: URL, in browser: BrowserModel) -> Bool {
        guard ArchiveJob.isOn else { return false }
        let folder = browser.currentURL, job = start(ArchiveJob(extracting: false), in: browser)
        job.begin(destination.lastPathComponent, number: 1, of: 1)
        Task {
            var problem: String?
            do {
                try await Task.detached { try ArchiveJob.$current.withValue(job) { try ArchiveService.createZip(from: sources, at: destination) } }.value
            } catch {
                if !job.wasCancelled { problem = String(localized: "Couldn’t create the archive: \(error.localizedDescription)") }
            }
            finish(job, created: problem == nil && !job.wasCancelled ? [destination] : [], problem: problem, folder: folder, in: browser)
        }
        return true
    }

    private static func start(_ job: ArchiveJob, in browser: BrowserModel) -> ArchiveJob {
        browser.archiveJobs.append(job)
        guard ArchiveJob.isOn else { // sin progreso: la ruedita del original
            browser.detailTitle = String(localized: "Extracting Archive…"); browser.detailText = ""
            return job
        }
        Task {
            try? await Task.sleep(for: delay)
            if browser.archiveJobs.contains(where: { $0 === job }) { job.isShown = true; browser.objectWillChange.send() }
        }
        return job
    }

    private static func finish(_ job: ArchiveJob, created: [URL], overwritten: [URL] = [], problem: String?, folder: URL, in browser: BrowserModel) {
        browser.archiveJobs.removeAll { $0 === job }
        if !ArchiveJob.isOn { browser.detailTitle = nil }
        let ready = created + overwritten
        ready.forEach(FolderSizeService.shared.invalidate) // su tamaño se empezó a contar a medio extraer
        if browser.currentURL == folder {
            browser.reload()
            if !ready.isEmpty && !job.inBackground { ArchiveConflict.select(ready, in: browser) }
        }
        // Lo sobrescrito no se deshace: se llevaría también lo que ya había en la carpeta.
        if !created.isEmpty { browser.registerUndo { [weak browser] in browser?.undoCreation(created) } }
        if let problem { browser.errorMessage = problem }
    }

    /// Mide mientras dura: el total según el índice y lo que ya hay escrito en el destino.
    private static func watch(_ archive: URL, _ destination: URL, _ job: ArchiveJob) -> Task<Void, Never> {
        Task.detached(priority: .utility) {
            let counting = Task.detached { ArchiveJob.$current.withValue(job) { ArchiveSize.uncompressed(archive) } }
            let name = archive.lastPathComponent
            Task { let value = await counting.value; await MainActor.run { if job.name == name { job.total = value } } }
            while !Task.isCancelled {
                let start = Date(), written = ArchiveSize.written(in: destination)
                if Task.isCancelled { return }
                await MainActor.run { job.done = max(job.done, written) }
                // Con cientos de miles de archivos contar cuesta: se descansa cuatro veces lo que se tardó.
                try? await Task.sleep(for: .seconds(max(0.3, Date().timeIntervalSince(start) * 4)))
            }
        }
    }
}

// MARK: - Vistas

struct ArchiveProgressView: View {
    @ObservedObject var job: ArchiveJob
    let hide: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(job.extracting ? "Extracting “\(job.name)”" : "Compressing “\(job.name)”").font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if job.step.of > 1 { Text("\(job.step.number) of \(job.step.of)").foregroundStyle(.secondary) }
            }
            ArchiveProgressBar(job: job)
            HStack {
                Spacer()
                Button("Continue in Background", action: hide)
                Button("Cancel", role: .cancel) { job.cancel() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

struct ArchiveProgressBar: View {
    @ObservedObject var job: ArchiveJob

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let fraction = job.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
            HStack {
                Text(ArchiveProgressText.size(done: job.done, total: job.total, extracting: job.extracting))
                if let left = job.remaining() { Text(verbatim: "· " + ArchiveProgressText.remaining(left)) }
                Spacer()
                if let fraction = job.fraction { Text(fraction, format: .percent.precision(.fractionLength(0))) }
            }
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

enum ArchiveProgressText {
    static func size(done: Int64, total: Int64?, extracting: Bool) -> String {
        guard done > 0 else { return extracting ? String(localized: "Reading the archive…") : String(localized: "Compressing…") }
        let formatter = ByteCountFormatter()
        guard let total else { return formatter.string(fromByteCount: done) }
        return String(localized: "\(formatter.string(fromByteCount: min(done, total))) of \(formatter.string(fromByteCount: total))")
    }

    static func remaining(_ seconds: TimeInterval) -> String {
        let rounded = seconds < 60 ? max(5, (seconds / 5).rounded(.up) * 5) : (seconds / 60).rounded(.up) * 60 // sin bailar cada segundo
        return String(localized: "\(Duration.seconds(rounded).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))) left")
    }
}

/// En la barra de estado mientras sigue en segundo plano; al pulsar vuelve la ventana.
struct ArchiveJobBadge: View {
    @ObservedObject var job: ArchiveJob
    let show: () -> Void

    var body: some View {
        if !job.isShown && !job.name.isEmpty {
            Button(action: show) {
                HStack(spacing: 6) {
                    if let fraction = job.fraction { ProgressView(value: fraction).frame(width: 70) } else { ProgressView().controlSize(.mini) }
                    Text(verbatim: job.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 140)
                    if let fraction = job.fraction { Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                }
                .font(.caption)
            }
            .buttonStyle(HoverPressButtonStyle(padding: 3))
        }
    }
}

private struct ArchiveSheet: ViewModifier {
    @ObservedObject var browser: BrowserModel

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { browser.archiveJobs.first(where: \.isShown) }, set: { if $0 == nil { hide() } })) { job in
            ArchiveProgressView(job: job) { hide() }.interactiveDismissDisabled()
        }
    }

    private func hide() {
        if let job = browser.archiveJobs.first(where: \.isShown) { job.isShown = false; job.inBackground = true }
        browser.objectWillChange.send()
    }
}

extension View {
    func archiveProgressSheet(_ browser: BrowserModel) -> some View { modifier(ArchiveSheet(browser: browser)) }
}

/// Ajustes → Archivos → Abrir y borrar, junto a los formatos.
struct ArchiveProgressToggle: View {
    @AppStorage(ArchiveJob.key) private var on = false
    @StateObject private var sample: ArchiveJob = {
        let job = ArchiveJob(extracting: true)
        job.begin("Fotos.rar", number: 1, of: 1); job.done = 2_900_000_000; job.total = 5_400_000_000
        return job
    }()

    var body: some View {
        Toggle(isOn: $on) {
            Label("Show progress when extracting and compressing", systemImage: "hourglass")
            Text("How much is done, how long is left, Cancel, and Continue in Background (it stays in the status bar). Off: only a spinner, as before.")
        }
        SettingsPreviewBox(title: "Preview") {
            if on { ArchiveProgressBar(job: sample).frame(width: 300) } else { ProgressView().controlSize(.small) }
        }
    }
}
