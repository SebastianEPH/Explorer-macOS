import AppKit
import SwiftUI

/// Fork: limpieza periódica de lo que Explorer guarda para ir rápido: iconos, miniaturas, fotogramas,
/// tamaños y carpetas en memoria, y las respuestas de red en disco (`~/Library/Caches/…`).
/// Nunca toca archivos, ajustes ni contraseñas; se vuelve a crear al usarse.
/// `cache.cleanupDays`: 0 = nunca (original).
enum CacheCleanup {
    static let daysKey = "cache.cleanupDays"
    static let lastKey = "cache.lastCleanup"
    nonisolated(unsafe) private static var timer: Timer?

    static func isDue(days: Int, last: Date?, now: Date = .now) -> Bool {
        guard days > 0, let last else { return false }
        return now >= last.addingTimeInterval(Double(days) * 86_400)
    }

    /// Al abrir Explorer y cada hora (puede quedarse abierto semanas).
    @MainActor static func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { _ = check() } }
    }

    @discardableResult
    @MainActor static func check(_ defaults: UserDefaults = .standard, now: Date = .now, clean: @MainActor () -> Void = clearAll) -> Bool {
        let days = defaults.integer(forKey: daysKey)
        guard days > 0 else { return false }
        let last = defaults.object(forKey: lastKey) as? Date
        guard let last, last <= now else { defaults.set(now, forKey: lastKey); return false } // la cuenta empieza hoy
        guard isDue(days: days, last: last, now: now) else { return false }
        clean()
        defaults.set(now, forKey: lastKey)
        return true
    }

    @MainActor static func clearAll() {
        IconCache.clear()
        ThumbnailService.shared.clear()
        VideoFrames.clear()
        FolderSizeService.shared.invalidateAll()
        FolderMemoryStore.shared.clear()
        URLCache.shared.removeAllCachedResponses()
    }
}

/// Ajustes → Inicio → Pestañas, debajo de la memoria.
struct CacheCleanupSection: View {
    @AppStorage(CacheCleanup.daysKey) private var days = 0
    @State private var last = UserDefaults.standard.object(forKey: CacheCleanup.lastKey) as? Date

    var body: some View {
        Section("Cache Cleanup") {
            Picker(selection: $days) {
                Text("Never (original)").tag(0)
                Text("Every week").tag(7)
                Text("Every month").tag(30)
                Text("Every 3 months").tag(90)
            } label: {
                Label("Clear the cache", systemImage: "calendar.badge.clock")
                Text("Forgets the saved icons, thumbnails, folder sizes and folders. They are made again when needed. Your files, settings and passwords are never touched.")
            }
            LabeledContent {
                Button("Clear Now") {
                    CacheCleanup.clearAll()
                    last = .now
                    UserDefaults.standard.set(last, forKey: CacheCleanup.lastKey)
                }
            } label: {
                if days > 0 {
                    let next = (last ?? .now).addingTimeInterval(Double(days) * 86_400)
                    Label("Next cleanup: \(next.formatted(date: .long, time: .omitted))", systemImage: "clock")
                } else {
                    Label("No cleanup scheduled", systemImage: "clock")
                }
            }
        }
        .onChange(of: days) { _, _ in
            CacheCleanup.check()
            last = UserDefaults.standard.object(forKey: CacheCleanup.lastKey) as? Date
        }
    }
}
