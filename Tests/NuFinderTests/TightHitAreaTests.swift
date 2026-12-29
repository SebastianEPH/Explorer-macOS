import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Clic real en una celda como la de la vista de iconos: al costado del icono no cuenta; sobre él, sí.
/// Cada clic va en su propio proceso (solo el primero simulado es fiable).
@MainActor
struct TightHitAreaTests {
    static func clicks(tight: Bool, at point: CGPoint) async throws -> Int {
        _ = NSApplication.shared
        final class Counter { var value = 0 }
        let counter = Counter()
        let tile = HitTile(enabled: tight) { area in
            Button { counter.value += 1 } label: {
                VStack(spacing: 7) {
                    Color.blue.frame(width: 64, height: 64).hitPart()
                    Text("DevOps").hitPart()
                }
                .frame(width: 100, height: 90)
                .padding(7)
                .background(Color.gray)
                .contentShape(area)
            }
            .buttonStyle(.plain)
        }
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 114, height: 104), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tile)
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(700))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: 104 - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!)
            try await Task.sleep(for: .milliseconds(80))
        }
        try await Task.sleep(for: .milliseconds(400))
        return counter.value
    }

    @Test func besideTheIconDoesNothing() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                exit(try await TightHitAreaTests.clicks(tight: true, at: CGPoint(x: 6, y: 40)) == 0 ? 0 : 1)
            }.value
        }
    }

    @Test func onTheIconSelects() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                exit(try await TightHitAreaTests.clicks(tight: true, at: CGPoint(x: 57, y: 35)) == 1 ? 0 : 1)
            }.value
        }
    }

    @Test func offKeepsTheWholeTile() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                exit(try await TightHitAreaTests.clicks(tight: false, at: CGPoint(x: 6, y: 40)) == 1 ? 0 : 1)
            }.value
        }
    }

    @Test func searchStartsInTheOpenFolderOnlyWhenAsked() throws {
        let defaults = try #require(UserDefaults(suiteName: TestDefaults.name("SearchScope")))
        #expect(SearchScopeSettings.initialScope(defaults) == .subfolders)
        defaults.set(true, forKey: SearchScopeSettings.folderOnlyKey)
        #expect(SearchScopeSettings.initialScope(defaults) == .folder)
    }

    // La lupa abre la búsqueda solo en la pestaña donde se pulsa.
    @Test func searchOpensOnlyInItsTab() throws {
        let defaults = try #require(UserDefaults(suiteName: TestDefaults.name("SearchTabs")))
        let browser = BrowserModel(initialURL: FileManager.default.temporaryDirectory, restoresSession: false, defaults: defaults)
        let first = browser.activeTabID
        SearchButton.setOpen(true, in: browser)
        #expect(SearchButton.isOpen(in: browser))
        browser.newTab()
        #expect(!SearchButton.isOpen(in: browser))
        browser.selectTab(first)
        #expect(SearchButton.isOpen(in: browser))
        SearchButton.setOpen(false, in: browser)
        #expect(!SearchButton.isOpen(in: browser))
    }

    // La columna «Tipo» estrecha nunca corta «Carpeta».
    @Test func kindColumnFitsTheWordFolder() {
        for word in ["Carpeta", "Folder"] {
            let needed = (word as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
            let width = KindColumn.width(mode: "extension", folder: word)
            #expect(width.min >= needed + 12 && width.ideal == width.min && width.max == width.min && width.min <= needed + 16)
        }
        #expect(SizeColumn.width(narrow: false).ideal == 90 && SizeColumn.width(narrow: true).ideal < 90)
    }

    // En las pruebas ningún aviso espera un clic.
    @Test func alertsNeverWaitInTests() {
        #expect(CenteredAlerts.isUnattended() && !CenteredAlerts.isUnattended([:], program: "Explorer"))
        let alert = NSAlert(); alert.addButton(withTitle: "Sí"); alert.addButton(withTitle: "No")
        #expect(alert.runCentered() == .alertSecondButtonReturn)
    }
}
