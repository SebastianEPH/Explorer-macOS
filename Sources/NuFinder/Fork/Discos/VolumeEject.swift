import AppKit

/// Fork: expulsar discos (USB, imágenes ISO/DMG montadas) sin que falle porque el propio
/// Explorer lo tiene ocupado.
///
/// Antes `unmountAndEjectDevice` se llamaba en el hilo principal (la ventana se congelaba
/// mientras macOS desmontaba) y, si en ese momento se estaba calculando el tamaño de alguna
/// carpeta del disco (eso deja carpetas abiertas), macOS respondía «en uso» y no se reintentaba.
/// Ahora: se cancela ese trabajo, se expulsa en segundo plano y se reintenta unas veces.
enum VolumeEject {
    static let retriesKey = "volumes.ejectRetries"

    /// Intentos en total (Ajustes → Archivos → Paneles). Sin tocar nada: 1, como el original.
    static var attempts: Int {
        let stored = UserDefaults.standard.integer(forKey: retriesKey)
        return stored > 0 ? min(stored, 10) : 1
    }

    /// Hace falta un `eject` sustituible en pruebas: por defecto, el de macOS.
    /// `unmountVolume` (y no `unmountAndEjectDevice`) porque dice qué app tiene el disco ocupado,
    /// y con todas sus particiones: al terminar se puede desenchufar.
    nonisolated(unsafe) static var ejector: @Sendable (URL) throws -> Void = { url in
        final class Outcome: @unchecked Sendable { var error: Error? }
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        FileManager.default.unmountVolume(at: url, options: [.allPartitionsAndEjectDisk, .withoutUI]) { error in
            outcome.error = error
            done.signal()
        }
        done.wait() // siempre en segundo plano (`BackgroundWork`)
        if let error = outcome.error { throw error }
    }

    /// Motivo legible: si macOS dice qué programa lo está usando, su nombre.
    static func reason(_ error: Error) -> String {
        guard let pid = (error as NSError).userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? Int,
              let name = processName(pid_t(pid)) else { return error.localizedDescription }
        return String(localized: "“\(name)” is using it. Close it and try again.")
    }

    private static func processName(_ pid: pid_t) -> String? {
        if let name = NSRunningApplication(processIdentifier: pid)?.localizedName { return name }
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    @MainActor
    static func eject(_ url: URL, attempts: Int = attempts, pause: Duration = .milliseconds(600)) async throws {
        guard EjectingDisks.shared.begin(url) else { return } // ya se está expulsando
        defer { EjectingDisks.shared.end(url) }
        FolderSizeService.shared.cancelAll(under: url)
        var lastError: Error?
        for attempt in 1...max(1, attempts) {
            let ejector = ejector
            let result: Error? = await BackgroundWork.run {
                do { try ejector(url); return nil } catch { return error }
            }
            guard let result else { return }
            lastError = result
            if attempt < attempts { try? await Task.sleep(for: pause) }
        }
        if let lastError { throw lastError }
    }
}

/// Fork: discos que se están expulsando ahora, para enseñarlo en su botón y no pedirlo dos veces.
@MainActor
final class EjectingDisks: ObservableObject {
    static let shared = EjectingDisks()
    @Published private var paths: Set<String> = []

    func contains(_ url: URL) -> Bool { paths.contains(url.path) }
    func begin(_ url: URL) -> Bool { paths.insert(url.path).inserted }
    func end(_ url: URL) { paths.remove(url.path) }
}

/// Fork: cuántas carpetas calculan su tamaño a la vez.
/// Sin tocar nada: 2 (original). 0 = automático, la mitad de los núcleos del Mac.
enum FolderSizeParallel {
    static let key = "files.folderSizeParallel"

    static func count(setting: Int?, cores: Int) -> Int {
        guard let setting else { return 2 }
        if setting <= 0 { return max(2, cores / 2) }
        return min(setting, 64)
    }

    static var current: Int {
        count(setting: UserDefaults.standard.object(forKey: key) as? Int,
              cores: ProcessInfo.processInfo.activeProcessorCount)
    }
}

import SwiftUI

struct FolderSizeParallelPicker: View {
    @AppStorage(FolderSizeParallel.key) private var parallel = 2
    @AppStorage(VolumeEject.retriesKey) private var ejectRetries = 1
    private let cores = ProcessInfo.processInfo.activeProcessorCount

    var body: some View {
        Picker(selection: $parallel) {
            Text("2 (original)").tag(2)
            Text("Automatic (\(FolderSizeParallel.count(setting: 0, cores: cores)))").tag(0)
            ForEach([4, 8, 16], id: \.self) { Text("\($0)").tag($0) }
        } label: {
            Label("Folder sizes calculated at once", systemImage: "cpu")
            Text("More at once fills the Size column sooner. Automatic uses half of this Mac’s \(cores) cores.")
        }
        HStack(spacing: 4) {
            ForEach(0..<min(FolderSizeParallel.count(setting: parallel, cores: cores), 16), id: \.self) { _ in
                Image(systemName: "folder.fill").foregroundStyle(.tint)
            }
        }
        .font(.caption)
        .accessibilityHidden(true)
        Stepper(value: $ejectRetries, in: 1...10) {
            Label("Eject attempts: \(ejectRetries)", systemImage: "eject")
            Text("If a disk or mounted image (ISO, DMG) is busy, Explorer stops its own work on it and tries again. 1 = original.")
        }
        DiskCachesToggle()
    }
}
