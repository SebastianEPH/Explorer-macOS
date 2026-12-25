import Foundation

/// Fork: leer lo que escribe un programa mientras escribe. macOS solo guarda 64 KB sin leer: si se espera a
/// que el programa termine y luego se lee (como hacían `ArchiveService` y `GitStatusService`), con más
/// salida el programa espera a que se lea y Explorer a que termine, para siempre.
enum ProcessOutput {
    private final class Box: @unchecked Sendable { var data = Data() }

    static func run(_ process: Process, output: Pipe, errors: Pipe) throws -> (output: Data, errors: Data) {
        let job = ArchiveJob.current // si se cancela, este programa se corta
        if let job { try job.launch(process) } else { try process.run() }
        let box = Box(), done = DispatchSemaphore(value: 0), handle = errors.fileHandleForReading
        Thread.detachNewThread { box.data = handle.readDataToEndOfFile(); done.signal() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        done.wait()
        process.waitUntilExit()
        try job?.finished(process)
        return (data, box.data)
    }
}

/// Fork: ¿el patrón de «Renombrar varios» ya trae la extensión? («{name}.{ext}», «copia.txt»). El original
/// miraba el nombre ya formado y el punto de «Informe v1.2» le parecía una extensión.
enum BatchRenamePattern {
    static func hasExtension(_ pattern: String) -> Bool {
        if pattern.contains("{ext}") { return true }
        let literal = (pattern as NSString).pathExtension
        return !literal.contains("{") && !literal.contains("}") && literal.contains(where: \.isLetter)
    }
}
