import AppKit
import Testing
@testable import NuFinder

/// Mientras se arrastra el recuadro solo se repintan los archivos; la selección se aplica al soltar.
@MainActor
struct MarqueeSelectionTests {
    @Test func dragPreviewIsCheapAndAppliedOnRelease() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (window, browser, _) = try await WinChild.window([:], files: (0..<90).map { "Archivo \($0).txt" })
                window.setContentSize(NSSize(width: 1300, height: 800))
                browser.viewMode = .icons
                try await Task.sleep(for: .seconds(2))
                let urls = browser.items.map(\.url), marquee = MarqueeSelection.of(browser)
                var total = 0.0
                for step in 0..<40 {
                    let start = CFAbsoluteTimeGetCurrent()
                    marquee.show(Set(urls.prefix(1 + step % 24)))
                    redraw(window)
                    total += CFAbsoluteTimeGetCurrent() - start
                }
                let each = total / 40 * 1000
                try? "\(each)".write(toFile: NSTemporaryDirectory() + "marquee-ms.txt", atomically: true, encoding: .utf8)
                guard browser.selection.isEmpty else { exit(2) }
                marquee.commit(to: browser)
                guard browser.selection.count == 16, marquee.urls == nil else { exit(3) }
                exit(each < 16 ? 0 : 1)
            }.value
        }
    }
}

@MainActor private func redraw(_ window: NSWindow) {
    _ = RunLoop.main.run(mode: .default, before: Date())
    window.contentView!.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
}
