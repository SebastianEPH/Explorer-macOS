import Foundation
import Testing
@testable import NuFinder

struct SystemFilesTests {
    @Test func hidesMacOSFilesButNotYours() {
        let p = SystemFiles.patterns(UserDefaults(suiteName: TestDefaults.name("sf"))!)
        for name in [".DS_Store", ".localized", "._foto.jpg"] { #expect(SystemFiles.matches(name, patterns: p), "\(name)") }
        for name in [".gitignore", ".env", "DS_Store.txt", "foto.jpg"] { #expect(!SystemFiles.matches(name, patterns: p), "\(name)") }
    }

    @Test func offShowsThemAsBefore() {
        let d = UserDefaults(suiteName: TestDefaults.name("sf"))!
        d.set(false, forKey: SystemFiles.key)
        #expect(!SystemFiles.isOn(d))
        #expect(DefaultSettings.mine[SystemFiles.key] as? Bool == true)
    }

    /// Flujo: con los ocultos a la vista, .DS_Store y .localized no salen y .gitignore sí.
    @MainActor @Test func folderWithHiddenFilesShowsOnlyYours() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sf-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in [".DS_Store", ".localized", ".gitignore", "a.txt"] { try Data().write(to: dir.appending(path: n)) }
        UserDefaults.standard.register(defaults: [SystemFiles.key: true])
        let model = BrowserModel(initialURL: dir, restoresSession: false)
        model.showsHiddenFiles = true
        model.reload()
        for _ in 0..<100 where model.items.count < 4 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(Set(model.displayedItems.map(\.name)) == [".gitignore", "a.txt"])
    }
}
