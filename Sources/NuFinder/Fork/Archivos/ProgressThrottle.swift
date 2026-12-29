import Foundation

/// Fork: junta el progreso de una copia. Avisar a la interfaz por cada MB (cientos de veces por
/// segundo) redibujaba la lista y la barra lateral sin parar: los clics y las pestañas no respondían.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: TimeInterval
    private var pending: Int64 = 0
    private var last = Date()

    init(interval: TimeInterval = 0.1) { self.interval = interval }

    /// Bytes que toca enviar ya, o `nil` si todavía no ha pasado el intervalo.
    func add(_ bytes: Int64) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        pending += bytes
        guard Date().timeIntervalSince(last) >= interval else { return nil }
        last = Date()
        defer { pending = 0 }
        return pending
    }

    /// Lo que quede sin enviar.
    func flush() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        defer { pending = 0 }
        return pending
    }
}
