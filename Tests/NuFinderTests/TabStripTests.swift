import AppKit
import SwiftUI
import Testing
@testable import NuFinder

/// Pestañas que no caben: la última salía cortada contra el borde derecho, sin margen, sin su X y sin el «+».
@Suite(.serialized) @MainActor
struct TabStripTests {
    private static let margin: CGFloat = 8

    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TabStrip-\(UUID().uuidString)/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    /// Marcos de las pestañas, de izquierda a derecha, y hueco donde deben caber (en coordenadas de la ventana).
    private func measure(_ window: NSWindow) throws -> (tabs: [NSRect], strip: ClosedRange<CGFloat>) {
        let root = try #require(window.contentView?.superview)
        let tabs = views(MiddleClickReader.ReaderView.self, in: root).map { $0.convert($0.bounds, to: nil) }
            .filter { $0.height < 40 }.sorted { $0.minX < $1.minX }
        let end = try #require(views(WindowDragArea.DragView.self, in: root).first.map { $0.convert($0.bounds, to: nil).minX })
        let scroll = try #require(views(NSScrollView.self, in: root).first { scroll in
            views(MiddleClickReader.ReaderView.self, in: scroll).contains { $0.bounds.height < 40 }
        })
        return (tabs, scroll.convert(scroll.bounds, to: nil).minX...end)
    }

    private func stripWindow(_ browser: BrowserModel, width: CGFloat = 900) async throws -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: width, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: HStack(spacing: 0) { CompactTabs(); Spacer(minLength: 0) }.environmentObject(browser))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(600))
        return window
    }

    private func browser(_ names: [String]) throws -> BrowserModel {
        let browser = BrowserModel(initialURL: try folder(names[0]), restoresSession: false, defaults: UserDefaults(suiteName: TestDefaults.name("TabStrip"))!)
        for name in names.dropFirst() { browser.newTab(at: try folder(name)) }
        return browser
    }

    @Test func onlyTheWidestTabsShrink() {
        #expect(TabStripFit.widths(ideal: [100, 50, 200], available: 400) == [100, 50, 200], "si caben, no cambian")
        #expect(TabStripFit.widths(ideal: [100, 50, 300], available: 350) == [100, 50, 200], "solo la más ancha")
        #expect(TabStripFit.widths(ideal: [300, 50, 200], available: 350) == [150, 50, 150], "las anchas, iguales")
        #expect(TabStripFit.widths(ideal: [300, 40, 200], available: 100) == [90, 40, 90], "nunca por debajo del mínimo")
        #expect(TabStripFit.widths(ideal: [], available: 100).isEmpty)
        #expect(TabStripFit.widths(ideal: [300], available: .infinity) == [300])
    }

    // El caso de la captura: la última pestaña, activa y de nombre largo, no cabía.
    @Test func longNamesKeepTheSameMarginOnBothSides() async throws {
        let browser = try browser(["Proyectos de la empresa 2026", "d", "Documentos compartidos del equipo", "Descargas de la semana pasada", "InventariosAccesos_Aplicaciones"])
        let window = try await stripWindow(browser)
        defer { window.close() }
        let (tabs, strip) = try measure(window)
        #expect(tabs.count == 5)
        #expect(abs(tabs[0].minX - strip.lowerBound - Self.margin) < 1)
        #expect(strip.upperBound - tabs[4].maxX >= Self.margin, "la última acaba en \(tabs[4].maxX) y la barra en \(strip.upperBound)")
        for (left, right) in zip(tabs, tabs.dropFirst()) { #expect(right.minX >= left.maxX, "no se pisan") }
        #expect(tabs[1].width < 90, "las de nombre corto no cambian de ancho")
    }

    // Demasiadas para acortarlas: la tira se desplaza y la activa se ve entera, con margen a los dos lados.
    @Test func activeTabIsAlwaysFullyVisible() async throws {
        let browser = try browser((1...20).map { "Carpeta con nombre largo \($0)" })
        let window = try await stripWindow(browser)
        defer { window.close() }
        for index in [19, 9, 0, 12, 19] {
            browser.selectTab(browser.tabs[index].id)
            try await Task.sleep(for: .milliseconds(500))
            let (tabs, strip) = try measure(window)
            #expect(tabs[index].minX >= strip.lowerBound + Self.margin - 1, "pestaña \(index): \(tabs[index]) en \(strip)")
            #expect(tabs[index].maxX <= strip.upperBound - Self.margin + 1, "pestaña \(index): \(tabs[index]) en \(strip)")
        }
    }

    // Si caben, todo como antes: cada una con su ancho y el resto de la barra libre para mover la ventana.
    @Test func fewTabsKeepTheirWidth() async throws {
        let browser = try browser(["Fotos", "Documentos"])
        let window = try await stripWindow(browser)
        defer { window.close() }
        let compact = try measure(window)
        let plain = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        plain.isReleasedWhenClosed = false
        plain.contentView = NSHostingView(rootView: TabBarView().environmentObject(browser))
        defer { plain.close() }
        try await Task.sleep(for: .milliseconds(400))
        let original = views(MiddleClickReader.ReaderView.self, in: plain.contentView!).map { $0.bounds.width }.sorted()
        #expect(compact.tabs.map(\.width).sorted() == original)
        #expect(compact.strip.upperBound < 300, "la tira ocupa solo lo que necesita")
    }

    // Flujo: ventana de verdad con las pestañas arriba → se abren carpetas de nombre largo → la última se ve entera → al cerrarla, igual.
    @Test func realWindowNeverCutsTheActiveTab() async throws {
        UserDefaults.standard.register(defaults: [LayoutSettings.compactTopKey: true, LayoutSettings.roundedTabsKey: true])
        defer { UserDefaults.standard.register(defaults: [LayoutSettings.compactTopKey: false, LayoutSettings.roundedTabsKey: false]) }
        let root = try folder("Inicio del recorrido")
        _ = NSApplication.shared
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        WindowService.open(at: root)
        let window = try #require(try await TestWindows.window(at: root, excluding: before))
        defer { window.close() }
        let browser = try #require(KeyWindowFocus.shared.browser(for: window))
        window.setContentSize(NSSize(width: 1000, height: 500))
        for name in ["Documentos compartidos del equipo", "Descargas de la semana pasada", "InventariosAccesos_Aplicaciones"] {
            browser.newTab(at: try folder(name))
        }
        for count in [4, 3] {
            try await Task.sleep(for: .milliseconds(900))
            let (tabs, strip) = try measure(window)
            #expect(tabs.count == count)
            #expect(strip.upperBound - (tabs.last?.maxX ?? .infinity) >= Self.margin, "\(tabs) en \(strip)")
            browser.closeTab(browser.activeTabID)
        }
    }
}
