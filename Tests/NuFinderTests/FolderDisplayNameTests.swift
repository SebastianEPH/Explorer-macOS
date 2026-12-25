import Foundation
import Testing
@testable import NuFinder

struct FolderDisplayNameTests {
    private func defaults(_ on: Bool) -> UserDefaults {
        let d = UserDefaults(suiteName: TestDefaults.name("fdn"))!
        d.set(on, forKey: FolderDisplayName.key)
        return d
    }

    /// Arriba salía «.Trash» (fallaba sin el arreglo).
    @Test func trashShowsItsName() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
        #expect(FolderDisplayName.name(for: trash, defaults: defaults(true)) == String(localized: "Trash"))
        #expect(FolderDisplayName.name(for: URL(filePath: "/Volumes/Disco/.Trashes"), defaults: defaults(true)) == String(localized: "Trash"))
        #expect(FolderDisplayName.name(for: trash, defaults: defaults(false)) == ".Trash", "apagado = original")
    }

    @Test func normalFoldersKeepTheirName() {
        let dir = FileManager.default.temporaryDirectory.appending(path: "Mi carpeta")
        #expect(FolderDisplayName.name(for: dir, defaults: defaults(true)) == "Mi carpeta")
        #expect(DefaultSettings.mine[FolderDisplayName.key] as? Bool == true)
    }
}
