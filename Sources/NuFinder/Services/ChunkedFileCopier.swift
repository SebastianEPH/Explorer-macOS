import Darwin
import Foundation

final class TransferControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false
    let log = TransferLog() // Fork

    func setPaused(_ value: Bool) {
        condition.lock()
        paused = value
        condition.broadcast()
        condition.unlock()
    }

    func cancel() {
        condition.lock()
        cancelled = true
        paused = false
        condition.broadcast()
        condition.unlock()
    }

    var wasCancelled: Bool { condition.lock(); defer { condition.unlock() }; return cancelled } // Fork: QuickTransfer

    func checkpoint() throws {
        condition.lock()
        while paused && !cancelled { condition.wait() }
        let shouldCancel = cancelled
        condition.unlock()
        if shouldCancel { throw CocoaError(.userCancelled) }
    }
}

enum ChunkedFileCopier {
    static let chunkSize = 1024 * 1024

    static func transfer(
        source: URL,
        target: URL,
        move: Bool,
        control: TransferControl,
        progress: @escaping @Sendable (Int64) -> Void
    ) throws {
        try control.checkpoint()
        if move && sameVolume(source, target.deletingLastPathComponent()) {
            let bytes: Int64 = 0 // Fork: QuickTransfer, mover en el mismo disco no cuenta archivos
            try QuickTransfer.unlocking([source], relock: target) { try FileManager.default.moveItem(at: source, to: target) } // Fork: bloqueados (exFAT)
            control.log.finished(source) // Fork
            progress(bytes)
            return
        }

        let partial = target.deletingLastPathComponent()
            .appendingPathComponent(".nufinder-partial-\(UUID().uuidString)")
        do {
            try copyNode(source, to: partial, control: control, progress: progress, moving: move)
            try control.checkpoint()
            try FileManager.default.moveItem(at: partial, to: target)
            if move { try QuickTransfer.removeOriginal(source) } // Fork: bloqueados; si no se puede quitar, la copia se queda
        } catch {
            // Fork: QuickTransfer, al cancelar se queda lo ya copiado/movido (sin revertir).
            if QuickTransfer.isCancel(error), FileManager.default.fileExists(atPath: partial.path),
               (try? FileManager.default.moveItem(at: partial, to: target)) != nil {
                throw error
            }
            // Fork: al mover, lo que ya llegó ya no está en el origen: nunca se borra.
            if move, FileManager.default.fileExists(atPath: partial.path) { InterruptedTransfers.rescue(partial, as: target); throw error }
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    private static func copyNode(
        _ source: URL,
        to target: URL,
        control: TransferControl,
        progress: @escaping @Sendable (Int64) -> Void,
        moving: Bool = false // Fork: QuickTransfer, al mover se quita del origen cada archivo ya copiado
    ) throws {
        try control.checkpoint()
        let values = try source.resourceValues(forKeys: [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey
        ])

        if values.isSymbolicLink == true {
            let destination = try FileManager.default.destinationOfSymbolicLink(atPath: source.path)
            try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: destination)
            if moving { try? FileManager.default.removeItem(at: source) } // Fork: también los enlaces rotos
            control.log.finished(source) // Fork
            return
        }

        if values.isDirectory == true {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let children = try FileManager.default.contentsOfDirectory(
                at: source,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: []
            )
            for child in children {
                try copyNode(
                    child,
                    to: target.appendingPathComponent(child.lastPathComponent),
                    control: control,
                    progress: progress,
                    moving: moving
                )
            }
            copyMetadata(from: source, to: target)
            if moving { try? QuickTransfer.removeEvenIfLocked(source) } // Fork: QuickTransfer
            return
        }

        if values.isRegularFile == true {
            let input = try FileHandle(forReadingFrom: source) // Fork: antes de crear el destino (si no se puede leer, no queda uno vacío)
            FileManager.default.createFile(atPath: target.path, contents: nil)
            var finished = false // Fork: un archivo a medias nunca se queda (cancelar, disco lleno, error de lectura)
            defer { if !finished { try? FileManager.default.removeItem(at: target) } }
            let output = try FileHandle(forWritingTo: target)
            control.log.started(source) // Fork
            defer {
                try? input.close()
                try? output.close()
            }
            // Fork: sin `autoreleasepool` cada trozo leído se quedaba en RAM hasta acabar (copiar 60 GB ocupaba 60 GB).
            while try autoreleasepool(invoking: {
                guard let data = try input.read(upToCount: chunkSize), !data.isEmpty else { return false }
                try control.checkpoint()
                try output.write(contentsOf: data)
                progress(Int64(data.count))
                return true
            }) {}
            try output.synchronize()
            finished = true // Fork
            control.log.finished(source) // Fork
            copyMetadata(from: source, to: target)
            if moving { try? QuickTransfer.removeEvenIfLocked(source) } // Fork: QuickTransfer
            return
        }

        try FileManager.default.copyItem(at: source, to: target)
        control.log.finished(source) // Fork
    }

    private static func copyMetadata(from source: URL, to target: URL) {
        source.path.withCString { sourcePath in
            target.path.withCString { targetPath in
                _ = copyfile(sourcePath, targetPath, nil, copyfile_flags_t(COPYFILE_METADATA))
            }
        }
    }

    private static func sameVolume(_ source: URL, _ destination: URL) -> Bool {
        let sourceVolume = try? source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let destinationVolume = try? destination.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        guard let sourceVolume, let destinationVolume else { return false }
        return String(describing: sourceVolume) == String(describing: destinationVolume)
    }
}
