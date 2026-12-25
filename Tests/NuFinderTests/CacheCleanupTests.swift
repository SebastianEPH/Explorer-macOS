import Foundation
import Testing
@testable import NuFinder

@MainActor
struct CacheCleanupTests {
    // Flujo: el primer día empieza la cuenta; al mes borra una vez; y no repite hasta el mes siguiente.
    @Test func cleansOnceAMonth() {
        let d = UserDefaults(suiteName: TestDefaults.name("Clean"))!
        var cleaned = 0
        let start = Date(timeIntervalSince1970: 1_800_000_000), day = 86_400.0
        func check(_ days: Double) -> Bool { CacheCleanup.check(d, now: start + days * day) { cleaned += 1 } }
        #expect(!check(0) && d.object(forKey: CacheCleanup.lastKey) == nil, "sin tocar = nunca")
        d.set(30, forKey: CacheCleanup.daysKey)
        #expect(!check(0) && !check(29) && cleaned == 0)
        #expect(check(30) && !check(31) && !check(59) && cleaned == 1)
        #expect(check(60) && cleaned == 2)
        #expect(DefaultSettings.mine[CacheCleanup.daysKey] as? Int == 30)
    }
}
