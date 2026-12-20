import AppKit
import Testing
@testable import NuFinder

@MainActor
struct LiveDeleteTests {
    /// Mientras borra, lo ya borrado desaparece de la lista sin esperar al final (fallaba: solo `reload()` al acabar).
    @Test func itemsDisappearWhileDeleting() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "live-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["a", "b", "c"] { try "x".write(to: dir.appending(path: n), atomically: true, encoding: .utf8) }
        let model = BrowserModel(initialURL: dir, restoresSession: false)
        for _ in 0..<100 where model.items.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        let urls = model.items.map(\.url).sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(urls.count == 3)

        let old = LiveDelete.remove
        defer { LiveDelete.remove = old }
        final class Box: @unchecked Sendable { var counts: [Int] = [] }
        let box = Box()
        LiveDelete.remove = { url in
            try FileManager.default.removeItem(at: url)
            let seen = DispatchQueue.main.sync { MainActor.assumeIsolated { model.items.count } }
            box.counts.append(seen)
        }
        _ = await LiveDelete.run(urls, models: [model])
        #expect(box.counts == [3, 2, 1], "cada borrado ya se ve antes del siguiente")
        #expect(model.items.isEmpty)
    }

    @Test func alertOriginIsTheExactCenter() {
        let o = CenteredAlerts.origin(for: NSSize(width: 200, height: 100), in: NSRect(x: 0, y: 0, width: 1000, height: 800))
        #expect(o == NSPoint(x: 400, y: 350))
        #expect(DefaultSettings.mine[CenteredAlerts.key] as? Bool == true)
        #expect(!CenteredAlerts.isOn(UserDefaults(suiteName: "ca-\(UUID())")!), "apagado = original")
    }
}
