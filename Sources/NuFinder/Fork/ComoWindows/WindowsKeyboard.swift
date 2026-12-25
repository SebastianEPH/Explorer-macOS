import AppKit
import SwiftUI

/// Atajos del Explorador de Windows, traducidos al teclado del Mac (Ctrl → ⌘, Alt → ⌥).
/// Un monitor local: solo actúa en una ventana de Explorer, sin hojas abiertas y cuando no se
/// está escribiendo en un campo (renombrar, dirección, búsqueda), salvo Tab al renombrar.
@MainActor
enum WindowsKeyboard {
    private static var keyMonitor: Any?
    private static var wheelMonitor: Any?
    private static var wheelAccumulator: CGFloat = 0

    enum Action: Equatable {
        case openSelection, openInNewTab, rename, reload, focusSearch, focusAddress
        case back, forward, up, properties, first, last, trash, deletePermanently, copyPath
        case backspace, fullScreen
    }

    /// Qué hace cada tecla (pura, para probarla). `nil` = la tecla sigue su camino original.
    static func action(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Action? {
        let mods = flags.intersection([.command, .option, .shift, .control])
        switch (keyCode, mods) {
        case (36, []), (76, []): return .openSelection           // Intro
        case (36, [.command]), (76, [.command]): return .openInNewTab // Ctrl+Intro
        case (36, [.option]), (76, [.option]): return .properties // Alt+Intro
        case (120, []): return .rename                             // F2
        case (96, []): return .reload                              // F5
        case (99, []), (14, [.command]): return .focusSearch       // F3, Ctrl+E
        case (118, []), (37, [.command]), (2, [.option]): return .focusAddress // F4, Ctrl+L, Alt+D
        case (123, [.option]): return .back                        // Alt+←
        case (124, [.option]): return .forward                     // Alt+→
        case (126, [.option]): return .up                          // Alt+↑
        case (115, []): return .first                              // Inicio
        case (119, []): return .last                               // Fin
        case (117, []): return .trash                              // Supr (fn+⌫)
        case (117, [.shift]), (51, [.command, .option]): return .deletePermanently // ⇧Supr
        case (8, [.command, .shift]): return .copyPath             // Ctrl+⇧+C «Copiar como ruta de acceso»
        case (51, []): return .backspace                           // Retroceso
        case (103, []): return .fullScreen                         // F11
        default: return nil
        }
    }

    static func start() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event) ? nil : event
        }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            handleWheel(event) ? nil : event
        }
    }

    /// La ventana de Explorer activa, sin hojas ni alertas encima.
    private static func activeBrowser(for event: NSEvent) -> (NSWindow, BrowserModel)? {
        guard let window = event.window ?? NSApp.keyWindow,
              window.attachedSheet == nil, NSApp.modalWindow == nil,
              KeyWindowFocus.shared.isBrowserWindow(window) else { return nil }
        // Ventana activa: el panel con el foco (panel dividido); si no, el modelo de esa ventana.
        let browser = window.isKeyWindow ? KeyWindowFocus.shared.browser : KeyWindowFocus.shared.browser(for: window)
        return browser.map { (window, $0) }
    }

    private static func isTyping(in window: NSWindow) -> Bool {
        window.firstResponder is NSText
    }

    static func handle(_ event: NSEvent) -> Bool {
        guard let (window, browser) = activeBrowser(for: event) else { return false }
        // Tab al renombrar: guarda el nombre y pasa al siguiente archivo, como Windows.
        if event.keyCode == 48, browser.renameTarget != nil, WindowsExplorer.isOn(WindowsExplorer.keysKey) {
            return renameNext(browser, window: window, backwards: event.modifierFlags.contains(.shift))
        }
        guard !isTyping(in: window), browser.renameTarget == nil, !browser.isEditingAddress else { return false }
        if TypeToSelect.handle(event, in: browser) || WindowsGrid.handle(event, in: browser, window: window) { return true }
        guard let action = action(keyCode: event.keyCode, flags: event.modifierFlags) else { return false }
        if action == .backspace {
            switch WindowsExplorer.backspace() {
            case .off: return false
            case .back: browser.goBack(); return true
            case .trash: return perform(.trash, browser, window)
            }
        }
        guard WindowsExplorer.isOn(WindowsExplorer.keysKey) else { return false }
        return perform(action, browser, window)
    }

    private static func perform(_ action: Action, _ browser: BrowserModel, _ window: NSWindow) -> Bool {
        let selected = browser.displayedItems.filter { browser.selection.contains($0.url) }
        switch action {
        case .openSelection:
            guard !selected.isEmpty else { return false }
            openItems(selected, in: browser)
        case .openInNewTab:
            let folders = selected.filter(\.isDirectory)
            guard !folders.isEmpty else { return false }
            folders.forEach { browser.newTab(at: $0.url) }
        case .rename:
            guard let first = selected.first else { return false }
            browser.selection = [first.url]
            browser.renameTarget = first.url
        case .reload: browser.reload()
        case .focusSearch: browser.requestSearchFocus()
        case .focusAddress: browser.requestAddressFocus()
        case .back: browser.goBack()
        case .forward: browser.goForward()
        case .up: browser.goUp()
        case .properties:
            guard !selected.isEmpty else { return false }
            browser.showInfoForSelection()
        case .first, .last:
            let items = browser.displayedItems
            guard let item = action == .first ? items.first : items.last else { return false }
            browser.select(item.url)
            WindowsSelection.reveal(item.url, in: browser)
        case .trash:
            guard !selected.isEmpty else { return false }
            browser.moveSelectionToTrash()
        case .deletePermanently:
            guard !selected.isEmpty else { return false }
            WindowsDelete.deletePermanently(selected.map(\.url), browser: browser)
        case .copyPath:
            guard !selected.isEmpty else { return false }
            FileActionService.copyPaths(selected.map(\.url))
        case .fullScreen: window.toggleFullScreen(nil)
        case .backspace: return false
        }
        return true
    }

    /// Intro con varios elementos: un archivo se abre con su app; una sola carpeta se abre aquí;
    /// varias carpetas, cada una en su pestaña (Windows abre ventanas; aquí pestañas, como la rueda).
    private static func openItems(_ items: [FileItem], in browser: BrowserModel) {
        let folders = items.filter(PackageOpen.isFolder)
        let files = items.filter { !PackageOpen.isFolder($0) }
        files.forEach { browser.open($0) }
        if folders.count == 1 && files.isEmpty { browser.open(folders[0]); return }
        folders.forEach { browser.newTab(at: $0.url) }
    }

    private static func renameNext(_ browser: BrowserModel, window: NSWindow, backwards: Bool) -> Bool {
        guard let target = browser.renameTarget,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        let items = browser.displayedItems
        guard let index = items.firstIndex(where: { $0.url == target }) else { return false }
        let nextIndex = index + (backwards ? -1 : 1)
        let newName = editor.string
        let renamed = target.deletingLastPathComponent().appendingPathComponent(newName.trimmingCharacters(in: .whitespacesAndNewlines))
        browser.rename(target, to: newName)
        guard browser.renameTarget == nil else { return true } // el nombre no valía: se queda editándolo
        guard items.indices.contains(nextIndex) else { browser.selection = [renamed]; return true }
        let next = items[nextIndex].url
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            browser.selection = [next]
            browser.renameTarget = next
            WindowsSelection.reveal(next, in: browser)
        }
        return true
    }

    /// ⌘ + rueda (Ctrl + rueda en Windows): iconos más grandes o más pequeños.
    private static func handleWheel(_ event: NSEvent) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.zoomWheelKey),
              event.modifierFlags.intersection([.command, .option, .shift, .control]) == [.command],
              let (_, browser) = activeBrowser(for: event) else { return false }
        wheelAccumulator += event.scrollingDeltaY
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 24 : 1
        guard abs(wheelAccumulator) >= step else { return true }
        let bigger = wheelAccumulator > 0
        wheelAccumulator = 0
        let defaults = UserDefaults.standard
        if browser.viewMode != .icons {
            if bigger { browser.viewMode = .icons }
            return true
        }
        _ = defaults
        let current = WindowsFolderViews.effectiveIconSize(for: browser)
        let next = WindowsSelection.zoomed(current, bigger: bigger)
        if next == current, !bigger { browser.viewMode = .list; return true } // más pequeño que lo mínimo: lista, como Windows
        WindowsFolderViews.setIconSize(next, for: browser) // en la carpeta, como Windows
        return true
    }
}
