import AppKit
import Foundation
import Testing
@testable import NuFinder

@Suite(.serialized) @MainActor
struct DiskOpeningTests {
    @Test func volumeFromTextOnly() {
        #expect(DiskOpening.volume(of: "/Volumes/HDD 1TB/a/b") == "HDD 1TB")
        #expect(DiskOpening.volume(of: "/Volumes") == nil)
        #expect(DiskOpening.volume(of: "/Users/x") == nil)
    }

    // Flujo: clic en un disco que tarda → la ventana sigue libre y con «Abriendo» → luego entra.
    @Test func enteringASlowDiskDoesNotBlock() async throws {
        try await TestDisk.withSmallDisk { disk in
            let old = DiskOpening.wake
            defer { DiskOpening.wake = old }
            DiskOpening.wake = { _ in Thread.sleep(forTimeInterval: 0.6) }
            UserDefaults.standard.set(true, forKey: DiskOpening.key)
            let start = FileManager.default.temporaryDirectory
            let browser = BrowserModel(initialURL: start, restoresSession: false)
            let began = Date()
            browser.navigate(to: disk)
            #expect(Date().timeIntervalSince(began) < 0.3)
            #expect(DiskOpening.of(browser).url != nil)
            #expect(browser.currentURL.standardizedFileURL.path == start.standardizedFileURL.path || DiskOpening.volume(of: browser.currentURL.path) == nil)
            for _ in 0..<60 where DiskOpening.of(browser).url != nil { try await Task.sleep(for: .milliseconds(50)) }
            #expect(DiskOpening.volume(of: browser.currentURL.path) == DiskOpening.volume(of: disk.path))
        }
    }

    // Ir a otro sitio mientras despierta cancela la espera.
    @Test func goingElsewhereCancelsTheWait() async throws {
        let old = DiskOpening.wake
        defer { DiskOpening.wake = old }
        DiskOpening.wake = { _ in Thread.sleep(forTimeInterval: 0.3) }
        UserDefaults.standard.set(true, forKey: DiskOpening.key)
        let start = FileManager.default.temporaryDirectory
        let browser = BrowserModel(initialURL: start, restoresSession: false)
        browser.navigate(to: URL(fileURLWithPath: "/Volumes/NoEstá"))
        browser.navigate(to: URL(fileURLWithPath: "/usr"))
        try await Task.sleep(for: .milliseconds(600))
        #expect(browser.currentURL.path == "/usr" && browser.errorMessage == nil)
    }

    @Test func previewIsPerWindowOnlyWhenClean() {
        let defaults = UserDefaults(suiteName: TestDefaults.name("Preview"))!
        defaults.set(false, forKey: WindowPreview.key)
        defaults.set(true, forKey: WindowSplitPanes.cleanKey)
        let panes = WindowPreview(defaults: defaults)
        let one = BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false)
        let two = BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false)
        panes.set(true, for: one)
        #expect(panes.isOn(one) && !panes.isOn(two) && !defaults.bool(forKey: WindowPreview.key))
        defaults.set(false, forKey: WindowSplitPanes.cleanKey)
        panes.set(true, for: two)
        #expect(panes.isOn(one) && defaults.bool(forKey: WindowPreview.key))
    }

    @Test func hiddenFilesStayInTheirWindow() {
        UserDefaults.standard.set(true, forKey: WindowSplitPanes.cleanKey)
        UserDefaults.standard.set(false, forKey: BehaviorSettings.hiddenByDefaultKey)
        let one = BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false)
        HiddenFilesButton.press(from: one)
        #expect(one.showsHiddenFiles && !UserDefaults.standard.bool(forKey: BehaviorSettings.hiddenByDefaultKey))
    }
}
