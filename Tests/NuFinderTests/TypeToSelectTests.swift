import AppKit
import Foundation
import Testing
@testable import NuFinder

/// Pulsar una letra salta al elemento que empieza por ella y, repitiéndola, al siguiente (como Windows).
@MainActor
struct TypeToSelectTests {
    /// Tecla de verdad, por el mismo camino que en la app (monitor de teclas + ventana).
    static func press(_ chars: String, code: UInt16 = 0, in window: NSWindow) async throws {
        let event = WinChild.key(code, chars, in: window)
        if !WindowsKeyboard.handle(event) { window.sendEvent(event) }
        try await Task.sleep(for: .milliseconds(80))
    }

    static func run(_ view: FileViewMode) async throws -> Int32 {
        let (window, browser, _) = try await WinChild.window(
            [WindowsExplorer.typeAheadCycleKey: true, WindowsExplorer.gridKeysKey: true],
            files: ["#SUB/", "Activators/", "Android - APK/", "api personal/", "BIOS/", "Compression/"])
        browser.viewMode = view
        try await WinChild.loaded(browser)
        window.makeFirstResponder(nil) // nada con el foco, como tras pulsar un icono
        func selected() -> [String] { browser.selection.map(\.lastPathComponent) }
        guard let start = WinChild.url(browser, "Compression") else { return 2 }
        browser.select(start)
        try await Task.sleep(for: .milliseconds(200))
        for (step, name) in ["Activators", "Android - APK", "api personal", "Activators"].enumerated() {
            try await press("a", in: window)
            if selected() != [name] { fputs("letra \(step): \(selected())\n", stderr); return 10 + Int32(step) }
        }
        try await Task.sleep(for: .milliseconds(900)) // otra palabra
        try await press("a", in: window); try await press("p", in: window)
        if selected() != ["api personal"] { fputs("ap: \(selected())\n", stderr); return 20 }
        try await Task.sleep(for: .milliseconds(900))
        try await press("#", in: window)
        if selected() != ["#SUB"] { return 21 }
        try await press("\u{F703}", code: 124, in: window)
        if view != .list, selected() != ["Activators"] { fputs("flecha: \(selected())\n", stderr); return 30 }
        if view != .list { // ↓ baja una fila de verdad (sale de «Activators» sin ir al de al lado) y ↑ vuelve
            try await press("\u{F701}", code: 125, in: window)
            let down = selected()
            try await press("\u{F700}", code: 126, in: window)
            if down == ["Activators"] || selected() == down { fputs("filas: \(down) \(selected())\n", stderr); return 31 }
        }
        // Con el cursor en un campo de texto, las letras son del campo.
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let before = selected()
        if WindowsKeyboard.handle(WinChild.key(0, "b", in: window)) || selected() != before { return 40 }
        return 0
    }

    @Test func matching() {
        #expect(TypeToSelect.matches("Álbum", "a") && TypeToSelect.matches("Data Base", "data b") && !TypeToSelect.matches("Mapa", "a"))
    }

    // Un nombre de dos líneas no descoloca los demás iconos de su fila, y las flechas siguen contando bien las columnas.
    @Test func longNamesKeepTheRowAligned() async {
        await #expect(processExitsWith: .success) {
            try await Task { @MainActor in
                let (_, browser, _) = try await WinChild.window(
                    [WindowsExplorer.gridKeysKey: true], files: ["Amanecer en la costa del norte de agosto/", "Bosque/", "Campo/"])
                browser.viewMode = .icons
                try await WinChild.loaded(browser)
                try await Task.sleep(for: .milliseconds(500))
                let frames = browser.items.compactMap { WindowsGrid.shown(in: browser)[$0.url] }
                let tops = Set(frames.map { ($0.minY).rounded() }), heights = Set(frames.map { $0.height.rounded() })
                fputs("alineación: \(frames)\n", stderr)
                guard frames.count == 3, heights.count > 1 else { exit(2) }
                exit(tops.count == 1 && WindowsSelection.columns(frames: WindowsGrid.shown(in: browser), items: browser.items) == 3 ? 0 : 1)
            }.value
        }
    }

    @Test func icons() async {
        await #expect(processExitsWith: .success) { try await Task { @MainActor in exit(try await TypeToSelectTests.run(.icons)) }.value }
    }

    @Test func compact() async {
        await #expect(processExitsWith: .success) { try await Task { @MainActor in exit(try await TypeToSelectTests.run(.compact)) }.value }
    }

    @Test func list() async {
        await #expect(processExitsWith: .success) { try await Task { @MainActor in exit(try await TypeToSelectTests.run(.list)) }.value }
    }
}
