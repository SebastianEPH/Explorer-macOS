import Foundation
import Testing
@testable import NuFinder

struct DiskIconsTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: TestDefaults.name("DiskIcons"))! }

    @Test func originalUntilChanged() {
        let d = defaults()
        #expect(DiskIcons.symbol(for: URL(filePath: "/"), default: "internaldrive", defaults: d) == "internaldrive")
        #expect(DefaultSettings.mine[DiskIcons.startupAppleKey] as? Bool == true)
    }

    @Test func appleOnStartupDiskOnly() {
        let d = defaults()
        d.set(true, forKey: DiskIcons.startupAppleKey)
        #expect(DiskIcons.symbol(for: URL(filePath: "/"), default: "internaldrive", defaults: d) == "apple.logo")
        #expect(DiskIcons.symbol(for: URL(filePath: "/Volumes/NVMe 2TB"), default: "externaldrive", defaults: d) == "externaldrive")
    }

    /// Flujo: elegir un icono → se usa; «Automático» → vuelve el de siempre (y sube la versión para redibujar).
    @Test func chosenIconWinsAndAutomaticResets() {
        let d = defaults()
        d.set(true, forKey: DiskIcons.startupAppleKey)
        let disk = URL(filePath: "/Volumes/NVMe 2TB")
        DiskIcons.setCustom("gamecontroller", for: disk, defaults: d)
        #expect(DiskIcons.symbol(for: disk, default: "externaldrive", defaults: d) == "gamecontroller")
        DiskIcons.setCustom("star", for: URL(filePath: "/"), defaults: d)
        #expect(DiskIcons.symbol(for: URL(filePath: "/"), default: "internaldrive", defaults: d) == "star")
        DiskIcons.setCustom("", for: disk, defaults: d)
        #expect(DiskIcons.symbol(for: disk, default: "externaldrive", defaults: d) == "externaldrive")
        #expect(d.integer(forKey: DiskIcons.versionKey) == 3)
    }
}
