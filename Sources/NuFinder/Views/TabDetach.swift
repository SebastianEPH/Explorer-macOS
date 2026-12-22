import AppKit
import SwiftUI

/// Fork: arrastrar una pestaña fuera de la barra la separa en una ventana nueva (como Chrome o el
/// Explorador de Windows 11). Si se suelta sobre otra ventana de Explorer, pasa a ser una pestaña de esa.
/// `tabs.detachByDrag` apagado = original (las pestañas no se arrastran).
enum TabDetach {
    static let enabledKey = "tabs.detachByDrag"
    /// Cuánto hay que alejarla de la barra (arriba o abajo) para separarla.
    static let threshold: CGFloat = 40

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// ¿Se separa al soltar? La última pestaña y las fijadas no.
    static func shouldDetach(translation: CGSize, tabCount: Int, isPinned: Bool) -> Bool {
        tabCount > 1 && !isPinned && abs(translation.height) >= threshold
    }

    /// Abrir la ventana nueva; se sustituye en pruebas.
    nonisolated(unsafe) static var openWindow: @MainActor (URL, NSPoint?) -> Void = { WindowService.open(at: $0, topLeft: $1) }

    /// Separa la pestaña. `screenPoint` = dónde se soltó (coordenadas de pantalla).
    @MainActor @discardableResult
    static func detach(_ id: UUID, from browser: BrowserModel, at screenPoint: NSPoint?) -> Bool {
        guard let tab = browser.tabs.first(where: { $0.id == id }),
              shouldDetach(translation: CGSize(width: 0, height: threshold), tabCount: browser.tabs.count, isPinned: tab.isPinned)
        else { return false }
        if let point = screenPoint, let other = browserWindow(at: point, excluding: browser) {
            other.newTab(at: tab.url)
        } else {
            openWindow(tab.url, screenPoint)
        }
        browser.closeTab(id)
        return true
    }

    /// Otra ventana de Explorer bajo el punto (la de más arriba).
    @MainActor
    static func browserWindow(at point: NSPoint, excluding browser: BrowserModel) -> BrowserModel? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard let window = NSApp.windows.first(where: { $0.windowNumber == number }),
              let other = KeyWindowFocus.shared.browser(for: window), other !== browser else { return nil }
        return other
    }
}

private struct TabDetachModifier: ViewModifier {
    let tabID: UUID
    let browser: BrowserModel
    @AppStorage(TabDetach.enabledKey) private var enabled = false
    @State private var offset: CGSize = .zero

    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(offset)
                .opacity(abs(offset.height) >= TabDetach.threshold ? 0.6 : 1)
                .zIndex(offset == .zero ? 0 : 1)
                .gesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .onChanged { offset = $0.translation }
                        .onEnded { value in
                            let translation = value.translation
                            withAnimation(.easeOut(duration: 0.15)) { offset = .zero }
                            let tab = browser.tabs.first { $0.id == tabID }
                            if TabDetach.shouldDetach(translation: translation, tabCount: browser.tabs.count,
                                                      isPinned: tab?.isPinned ?? true) {
                                TabDetach.detach(tabID, from: browser, at: NSEvent.mouseLocation)
                            }
                        }
                )
        } else {
            content
        }
    }
}

extension View {
    /// Arrastrar la pestaña fuera de la barra = ventana nueva (`tabs.detachByDrag`).
    func tabDetach(_ id: UUID, browser: BrowserModel) -> some View {
        modifier(TabDetachModifier(tabID: id, browser: browser))
    }
}

/// Ajustes → Archivos → Ratón: separar pestañas arrastrando.
struct TabDetachSection: View {
    @AppStorage(TabDetach.enabledKey) private var enabled = false

    var body: some View {
        Section("Tabs") {
            TabDetachPreview(enabled: enabled)
            Toggle(isOn: $enabled) {
                Label("Drag a tab out to open it in a new window", systemImage: "macwindow.on.rectangle")
                Text("Pull a tab up or down out of the tab bar and let go: it becomes its own window where you drop it. Drop it on another Explorer window to add it there as a tab. Pinned tabs and the last tab stay. Off: tabs can't be dragged, as before.")
            }
        }
    }
}

private struct TabDetachPreview: View {
    let enabled: Bool

    var body: some View {
        HStack(spacing: 18) {
            window(tabs: enabled ? ["Documents"] : ["Documents", "Downloads"])
            Image(systemName: enabled ? "arrow.right" : "nosign")
                .foregroundStyle(enabled ? Color.accentColor : .secondary)
            if enabled { window(tabs: ["Downloads"]) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    private func window(tabs: [LocalizedStringKey]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { index, name in
                    HStack(spacing: 3) {
                        Image(systemName: "folder").font(.caption2)
                        Text(name).font(.caption)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(index == 0 ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.12)).frame(height: 34)
        }
        .padding(6)
        .frame(width: 150)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
    }
}
