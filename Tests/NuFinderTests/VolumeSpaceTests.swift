import Foundation
import Testing
@testable import NuFinder

struct VolumeSpaceTests {
    /// exFAT: la clave «important» da 0 aunque haya 1,5 TB libres.
    @Test func exFATZeroFallsBackToRealFreeSpace() {
        #expect(VolumeSpace.best(important: 0, available: 1_508_875_698_176) == 1_508_875_698_176)
        #expect(VolumeSpace.best(important: nil, available: 500) == 500)
        #expect(VolumeSpace.best(important: 900, available: 500) == 900)   // APFS: como el original
        #expect(VolumeSpace.best(important: 0, available: 0) == 0)          // lleno de verdad
    }

    /// El disco de arranque sigue dando un número > 0.
    @Test func bootDiskHasSpace() {
        #expect((VolumeSpace.available(at: URL(fileURLWithPath: "/")) ?? 0) > 0)
        #expect((StatusBarSettings.freeSpace(at: URL(fileURLWithPath: NSHomeDirectory())) ?? 0) > 0)
    }
}
