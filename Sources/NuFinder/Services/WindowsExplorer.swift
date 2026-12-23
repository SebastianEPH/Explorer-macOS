import AppKit
import SwiftUI

/// Fork: comportamiento del Explorador de archivos de Windows 11 (teclado, crear, renombrar,
/// pegar, borrar, barra de direcciones). Cada parte tiene su ajuste en Ajustes → Archivos →
/// «Como Windows 11»; todas apagadas = comportamiento original. Encendidas en `DefaultSettings.mine`.
enum WindowsExplorer {
    static let keysKey = "windows.keys"                  // Intro abre, F2, F5, ⌥←/→/↑, Inicio/Fin…
    static let backspaceKey = "windows.backspace"        // "back" | "trash" | "off"
    static let upFromDiskKey = "windows.upFromDiskToHome" // ↑ en la raíz de un disco → «Este Mac» (como «Este equipo»)
    static let newItemsInlineKey = "windows.newInline"   // «Nueva carpeta» creada ya, con el nombre editable
    static let renameStemKey = "windows.renameStem"      // al renombrar, seleccionar el nombre sin la extensión
    static let extensionWarningKey = "windows.extensionWarning"
    static let copyNamesKey = "windows.copyNames"        // «foto - copia.jpg», «foto (2).jpg»
    static let selectPastedKey = "windows.selectPasted"
    static let selectNextAfterDeleteKey = "windows.selectNextAfterDelete"
    static let selectChildOnUpKey = "windows.selectChildOnUp"
    static let addressBarKey = "windows.addressBar"      // cmd, %USERPROFILE%, rutas relativas, apps…
    static let typeAheadCycleKey = "windows.typeAheadCycle"
    static let gridKeysKey = "windows.gridKeys"          // flechas por columnas reales y ⇧ amplía
    static let zoomWheelKey = "windows.zoomWheel"        // ⌘ + rueda = tamaño de iconos

    static func isOn(_ key: String, _ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }

    enum Backspace: String, CaseIterable, Identifiable {
        case off, back, trash
        var id: String { rawValue }
    }

    static func backspace(_ defaults: UserDefaults = .standard) -> Backspace {
        Backspace(rawValue: defaults.string(forKey: backspaceKey) ?? "") ?? .off
    }
}

// MARK: - Teclado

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
        let folders = items.filter(\.isDirectory)
        let files = items.filter { !$0.isDirectory }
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

// MARK: - Selección

@MainActor
enum WindowsSelection {
    /// Tamaño de iconos con ⌘ + rueda (mismo rango que «Iconos más grandes/pequeños»).
    nonisolated static func zoomed(_ size: Double, bigger: Bool) -> Double {
        min(128, max(32, size + (bigger ? 8 : -8)))
    }

    static func reveal(_ url: URL, in browser: BrowserModel) {
        for delay in [0.05, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                RevealScroll.requests.send(.init(browser: browser, url: url))
            }
        }
    }

    /// Al subir de carpeta (o volver atrás a una superior), Windows deja seleccionada la carpeta
    /// de la que se viene. Devuelve el hijo directo de `destination` en el camino a `previous`.
    nonisolated static func childToSelect(leaving previous: URL, arrivingAt destination: URL) -> URL? {
        let from = previous.standardizedFileURL.pathComponents
        let to = destination.standardizedFileURL.pathComponents
        guard from.count > to.count, Array(from.prefix(to.count)) == to else { return nil }
        return destination.standardizedFileURL.appendingPathComponent(from[to.count])
    }

    /// «Abrir ubicación del archivo»: su carpeta, con el archivo seleccionado y a la vista.
    static func openLocation(of url: URL, in browser: BrowserModel) {
        browser.searchText = ""
        browser.updateSearch()
        browser.navigate(to: url.deletingLastPathComponent())
        browser.selection = [url]
        reveal(url, in: browser)
    }

    /// Enganche de `BrowserModel.navigate`.
    static func afterNavigating(from previous: URL, to url: URL, in browser: BrowserModel) {
        if previous.standardizedFileURL != url.standardizedFileURL { WindowsFilter.clear(browser); WindowsHome.recordVisit(url) } // los filtros son de la carpeta
        guard WindowsExplorer.isOn(WindowsExplorer.selectChildOnUpKey),
              let child = childToSelect(leaving: previous, arrivingAt: url) else { return }
        browser.selection = [child]
        reveal(child, in: browser)
    }

    /// Tras borrar, Windows selecciona el elemento que queda en el sitio del primero borrado.
    nonisolated static func nextAfterRemoving(_ removed: Set<URL>, in items: [URL]) -> URL? {
        guard let first = items.firstIndex(where: removed.contains) else { return nil }
        let after = items[first...].first { !removed.contains($0) }
        return after ?? items[..<first].last { !removed.contains($0) }
    }

    /// Enganche de `moveSelectionToTrash`: qué seleccionar cuando se termine de borrar.
    static func selectionAfterDelete(_ removed: [URL], in browser: BrowserModel) -> URL? {
        guard WindowsExplorer.isOn(WindowsExplorer.selectNextAfterDeleteKey) else { return nil }
        return nextAfterRemoving(Set(removed), in: browser.displayedItems.map(\.url))
    }

    /// Enganche de `paste`: lo pegado queda seleccionado y a la vista.
    static func selectPasted(_ results: [FileTransferResult], in browser: BrowserModel) {
        guard WindowsExplorer.isOn(WindowsExplorer.selectPastedKey), !results.isEmpty else { return }
        let urls = results.map(\.destination)
        browser.selection = Set(urls)
        if let first = urls.first { reveal(first, in: browser) }
    }

    /// Búsqueda al escribir: la misma letra repetida va pasando por los que empiezan por ella,
    /// empezando después del seleccionado. `nil` = búsqueda original por prefijo.
    nonisolated static func typeAhead(_ buffer: String, in items: [FileItem], selection: Set<URL>,
                                      enabled: Bool = UserDefaults.standard.bool(forKey: WindowsExplorer.typeAheadCycleKey)) -> FileItem? {
        guard enabled, let letter = buffer.first, buffer.allSatisfy({ $0 == letter }) else { return nil }
        let matching = items.indices.filter { TypeToSelect.matches(items[$0].name, String(letter)) }
        guard !matching.isEmpty else { return nil }
        let current = items.firstIndex { selection.contains($0.url) } ?? -1
        let next = matching.first { $0 > current } ?? matching[0]
        return items[next]
    }

    /// Columnas reales de la cuadrícula, por la posición de las celdas en pantalla.
    nonisolated static func columns(frames: [URL: CGRect], items: [FileItem]) -> Int? {
        // La fila más llena de las que se ven: al desplazarse, la primera fila puede no estar dibujada.
        let rows = Dictionary(grouping: items.compactMap { frames[$0.url]?.midY }) { ($0 / 8).rounded() }
        return rows.values.map(\.count).max()
    }
}

/// Escribir para ir a un elemento, como Windows: una letra salta al primero que empieza por ella,
/// repetirla pasa al siguiente (y vuelve al principio), y varias seguidas buscan el nombre («data b»).
/// Va por el monitor de teclas: el `.onKeyPress` del autor solo llega si la vista tiene el foco, y las
/// de iconos y compacta nunca lo tienen. Con `windows.typeAheadCycle` apagado, el del autor.
@MainActor
enum TypeToSelect {
    private static var buffer = ""
    private static var lastKey: TimeInterval = 0
    private static weak var lastBrowser: BrowserModel?
    static let pause: TimeInterval = 0.75

    /// Sin distinguir mayúsculas ni tildes («a» encuentra «Álbum»).
    nonisolated static func matches(_ name: String, _ prefix: String) -> Bool {
        name.range(of: prefix, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
    }

    /// Qué elemento toca con lo escrito.
    nonisolated static func target(_ buffer: String, in items: [FileItem], selection: Set<URL>) -> FileItem? {
        WindowsSelection.typeAhead(buffer, in: items, selection: selection, enabled: true)
            ?? items.first { matches($0.name, buffer) }
    }

    static func handle(_ event: NSEvent, in browser: BrowserModel) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.typeAheadCycleKey), !HomePage.isHome(browser.currentURL),
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let text = event.characters, text.count == 1, let character = text.first else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastKey > pause || lastBrowser !== browser { buffer = "" }
        let isText = character.isLetter || character.isNumber || character.isPunctuation || character.isSymbol
        guard isText || character == " " && !buffer.isEmpty else { return false } // el espacio solo, vista rápida
        buffer.append(character.lowercased())
        lastKey = now
        lastBrowser = browser
        if let match = target(buffer, in: browser.displayedItems, selection: browser.selection) {
            browser.select(match.url)
            show(match.url, in: browser)
        }
        return true
    }

    /// Lo desplaza lo justo para que se vea.
    static func show(_ url: URL, in browser: BrowserModel) {
        RevealScroll.requests.send(.init(browser: browser, url: url, anchor: nil))
    }
}

/// Flechas en la cuadrícula: se mueve por las columnas que se ven y ⇧ amplía desde el ancla,
/// como Windows. Guarda ancla y foco por ventana (sin `ObjectIdentifier`: tabla con claves débiles).
@MainActor
enum WindowsGrid {
    private final class State { var anchor: URL?; var focus: URL? }
    private static let states = NSMapTable<BrowserModel, State>.weakToStrongObjects()

    private final class Frames { var value: [URL: CGRect] = [:] }
    private static let shownFrames = NSMapTable<BrowserModel, Frames>.weakToStrongObjects()

    /// Posición de las celdas en pantalla (la cuadrícula avisa al dibujarse).
    static func remember(_ frames: [URL: CGRect], for browser: BrowserModel) {
        let box = shownFrames.object(forKey: browser) ?? { let b = Frames(); shownFrames.setObject(b, forKey: browser); return b }()
        box.value = frames
    }

    /// Flechas sin depender del foco: la cuadrícula de SwiftUI no lo toma al pulsar un icono y
    /// `onMoveCommand` nunca llegaba. En la lista las lleva la propia tabla.
    static func handle(_ event: NSEvent, in browser: BrowserModel, window: NSWindow) -> Bool {
        guard browser.viewMode != .list, !HomePage.isHome(browser.currentURL),
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              !(window.firstResponder is NSSlider) else { return false }
        let direction: MoveCommandDirection
        switch event.keyCode {
        case 123: direction = .left
        case 124: direction = .right
        case 125: direction = .down
        case 126: direction = .up
        default: return false
        }
        return move(direction, frames: shownFrames.object(forKey: browser)?.value ?? [:], in: browser,
                    extending: event.modifierFlags.contains(.shift))
    }

    static func move(_ direction: MoveCommandDirection, frames: [URL: CGRect], in browser: BrowserModel,
                     extending: Bool = NSEvent.modifierFlags.contains(.shift)) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.gridKeysKey) else { return false }
        let items = browser.displayedItems
        guard !items.isEmpty else { return true }
        let state = states.object(forKey: browser) ?? { let s = State(); states.setObject(s, forKey: browser); return s }()
        if state.focus.map({ !browser.selection.contains($0) }) ?? true {
            state.focus = items.first { browser.selection.contains($0.url) }?.url
            state.anchor = state.focus
        }
        let current = state.focus.flatMap { url in items.firstIndex { $0.url == url } }
        let columns = WindowsSelection.columns(frames: frames, items: items) ?? 1
        let delta: Int
        switch direction {
        case .left: delta = -1
        case .right: delta = 1
        case .up: delta = -columns
        case .down: delta = columns
        @unknown default: delta = 0
        }
        let next = current.map { min(max(0, $0 + delta), items.count - 1) } ?? 0
        let url = items[next].url
        if extending, let anchor = state.anchor,
           let a = items.firstIndex(where: { $0.url == anchor }) {
            browser.selection = Set(items[min(a, next)...max(a, next)].map(\.url))
        } else {
            browser.selection = [url]
            state.anchor = url
        }
        state.focus = url
        TypeToSelect.show(url, in: browser)
        return true
    }
}

// MARK: - Crear, renombrar, copiar

@MainActor
enum WindowsNewItem {
    /// «Nueva carpeta», «Nueva carpeta (2)»… (nombres de Windows, traducidos).
    nonisolated static func uniqueName(_ base: String, ext: String = "", in directory: URL,
                                       exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        func name(_ n: Int) -> String {
            let stem = n == 1 ? base : "\(base) (\(n))"
            return ext.isEmpty ? stem : "\(stem).\(ext)"
        }
        var n = 1
        while exists(directory.appendingPathComponent(name(n))) { n += 1 }
        return directory.appendingPathComponent(name(n))
    }

    /// Enganche de `showsNewFolderPrompt`/`showsNewFilePrompt`: en vez de preguntar el nombre, crea
    /// el elemento y deja su nombre editable. Devuelve `true` si lo hizo (no hay que mostrar la alerta).
    static func createInline(folder: Bool, in browser: BrowserModel) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.newItemsInlineKey),
              let directory = HomePage.folderOnly(browser.currentURL) else { return false }
        let url = folder
            ? uniqueName(String(localized: "New folder"), in: directory)
            : uniqueName(String(localized: "New Text Document"), ext: "txt", in: directory)
        if folder { browser.createFolder(named: url.lastPathComponent) } else { browser.createFile(named: url.lastPathComponent) }
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        startRenaming(url, in: browser)
        return true
    }

    /// Deja el nombre de un elemento recién creado listo para escribir. La carpeta se vuelve a leer
    /// en segundo plano: antes se pedía el renombrado a los 0,12 s fijos y el elemento aún no estaba
    /// en la lista, así que no salía el campo. Ahora espera (hasta 3 s) a que aparezca.
    static func startRenaming(_ url: URL, in browser: BrowserModel) {
        let path = url.standardizedFileURL.path
        browser.selection = [url]
        WindowsSelection.reveal(url, in: browser)
        Task { @MainActor in
            for _ in 0..<60 {
                if let item = browser.items.first(where: { $0.url.standardizedFileURL.path == path }) {
                    browser.selection = [item.url]
                    try? await Task.sleep(for: .milliseconds(80)) // que el menú que lo pidió termine de cerrarse
                    browser.renameTarget = item.url
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// ↑ («Subir») en la raíz de un disco externo («/Volumes/X») o del de arranque («/»): Windows va a
/// «Este equipo»; el original subía a «/Volumes», una carpeta del sistema que no le sirve a nadie.
enum WindowsUp {
    /// ¿Es la raíz de un disco? «/» o «/Volumes/Nombre».
    nonisolated static func isDiskRoot(_ path: String) -> Bool {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        return parts == ["/"] || (parts.count == 3 && parts[1] == "Volumes")
    }

    /// Enganche en `BrowserModel.goUp`: true si ya llevó a «Este Mac».
    @MainActor static func goUpFromDisk(_ browser: BrowserModel) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.upFromDiskKey), isDiskRoot(browser.currentURL.path) else { return false }
        browser.navigate(to: HomePage.url)
        return true
    }
}

@MainActor
enum WindowsRename {
    /// Lo que se selecciona al empezar a renombrar: el nombre sin la extensión (archivos).
    nonisolated static func stemRange(of name: String, isDirectory: Bool) -> NSRange {
        let ns = name as NSString
        guard !isDirectory else { return NSRange(location: 0, length: ns.length) }
        let dot = ns.range(of: ".", options: .backwards)
        guard dot.location != NSNotFound, dot.location > 0 else { return NSRange(location: 0, length: ns.length) }
        return NSRange(location: 0, length: dot.location)
    }

    /// Enganche en `RenameField.onAppear`.
    static func selectStem(_ item: FileItem) {
        guard WindowsExplorer.isOn(WindowsExplorer.renameStemKey) else { return }
        let range = stemRange(of: item.name, isDirectory: item.isDirectory)
        // SwiftUI y AppKit vuelven a seleccionar todo al dar el foco (también al recuperarlo):
        // durante 1,5 s, mientras no se haya escrito, si está todo seleccionado se deja solo el nombre.
        let full = NSRange(location: 0, length: (item.name as NSString).length)
        for step in 1...30 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.05) {
                for window in NSApp.windows {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                          editor.string == item.name, editor.selectedRange() == full else { continue }
                    editor.setSelectedRange(range)
                }
            }
        }
    }

    nonisolated static func changesExtension(_ old: String, _ new: String) -> Bool {
        let a = (old as NSString).pathExtension.lowercased(), b = (new as NSString).pathExtension.lowercased()
        return a != b
    }

    /// Enganche en `BrowserModel.rename`: aviso de Windows al cambiar la extensión de un archivo.
    private static var isAsking = false

    static func confirmRename(_ url: URL, to name: String) -> Bool {
        // El aviso le quita el foco al campo y eso puede volver a pedir el renombrado: no preguntar dos veces.
        guard !isAsking else { return false }
        guard WindowsExplorer.isOn(WindowsExplorer.extensionWarningKey),
              !url.hasDirectoryPath, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true,
              changesExtension(url.lastPathComponent, name) else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Change the file name extension?")
        alert.informativeText = String(localized: "If you change a file name extension, the file might become unusable.")
        alert.addButton(withTitle: String(localized: "Yes"))
        alert.addButton(withTitle: String(localized: "No"))
        isAsking = true
        defer { isAsking = false }
        return alert.runCentered() == .alertFirstButtonReturn
    }
}

enum WindowsCopyName {
    /// Copiar y pegar en la misma carpeta: Windows no pregunta, crea la copia.
    static func isSameFolderCopy(_ source: URL, into directory: URL, move: Bool,
                                 enabled: Bool = UserDefaults.standard.bool(forKey: WindowsExplorer.copyNamesKey)) -> Bool {
        enabled && !move && source.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
    }

    /// Enganche de `FileOperationManager.uniqueDestination`. Pegar en la misma carpeta:
    /// «foto - copia.jpg», «foto - copia (2).jpg»; en otra carpeta con el nombre ocupado
    /// («Conservar ambos»): «foto (2).jpg». `nil` = nombres originales («foto 2.jpg»).
    static func unique(for source: URL, in directory: URL,
                       enabled: Bool = UserDefaults.standard.bool(forKey: WindowsExplorer.copyNamesKey),
                       exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL? {
        guard enabled else { return nil }
        let plain = directory.appendingPathComponent(source.lastPathComponent)
        guard exists(plain) else { return plain }
        let ext = source.pathExtension
        let stem = source.deletingPathExtension().lastPathComponent
        let sameFolder = source.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
        let base = sameFolder ? "\(stem) - \(String(localized: "copy-suffix", defaultValue: "Copy"))" : stem
        var n = sameFolder ? 1 : 2
        while true {
            let numbered = n == 1 ? base : "\(base) (\(n))"
            let candidate = directory.appendingPathComponent(ext.isEmpty ? numbered : "\(numbered).\(ext)")
            if !exists(candidate) { return candidate }
            n += 1
        }
    }
}

@MainActor
enum WindowsDelete {
    /// ⇧Supr de Windows: eliminar sin pasar por la Papelera, siempre preguntando.
    static func deletePermanently(_ urls: [URL], browser: BrowserModel) {
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = urls.count == 1
            ? String(localized: "Permanently delete “\(urls[0].lastPathComponent)”?")
            : String(localized: "Permanently delete these \(urls.count) items?")
        alert.informativeText = String(localized: "They won’t go to the Trash. This can’t be undone.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runCentered() == .alertFirstButtonReturn else { return }
        let next = WindowsSelection.nextAfterRemoving(Set(urls), in: browser.displayedItems.map(\.url))
        var failed: [String] = []
        for url in urls {
            do { try FileManager.default.removeItem(at: url) } catch { failed.append(url.lastPathComponent) }
        }
        browser.reload()
        browser.selection = WindowsExplorer.isOn(WindowsExplorer.selectNextAfterDeleteKey) ? Set([next].compactMap { $0 }) : []
        if !failed.isEmpty {
            browser.errorMessage = String(localized: "Couldn’t delete: \(failed.joined(separator: ", "))")
        }
    }
}

// MARK: - Barra de direcciones

/// Lo que entiende la barra de direcciones de Windows además de rutas: `cmd`/`powershell`/`wt`
/// abren la terminal aquí, `%USERPROFILE%` y compañía, `shell:downloads`…, rutas relativas a la
/// carpeta actual, `\` como separador, direcciones web y nombres de apps (`calc`, `notepad`).
@MainActor
enum WindowsAddressBar {
    enum Target: Equatable {
        case folder(URL), file(URL), terminal, web(URL), app(URL)
    }

    nonisolated static let terminalWords: Set<String> = ["cmd", "cmd.exe", "powershell", "pwsh", "wt", "terminal"]
    nonisolated static let appAliases: [String: String] = [
        "calc": "Calculator", "notepad": "TextEdit", "mspaint": "Preview", "control": "System Settings",
        "taskmgr": "Activity Monitor", "explorer": "Explorer",
    ]

    /// Pura (con `exists` sustituible) para probarla.
    nonisolated static func resolve(_ raw: String, current: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                    exists: (String) -> (exists: Bool, isDirectory: Bool) = WindowsAddressBar.fileExists,
                                    appFolders: [URL] = WindowsAddressBar.appFolders) -> Target? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if terminalWords.contains(lower) { return .terminal }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: text) { return .web(url) }
        if lower.hasPrefix("www."), let url = URL(string: "https://\(text)") { return .web(url) }

        var path = expandVariables(text, home: home).replacingOccurrences(of: "\\", with: "/")
        if let shell = shellFolder(lower, home: home) { path = shell.path }
        path = NSString(string: path).expandingTildeInPath
        let absolute = path.hasPrefix("/") ? URL(fileURLWithPath: path) : current.appendingPathComponent(path)
        let found = exists(absolute.standardizedFileURL.path)
        if found.exists { return found.isDirectory ? .folder(absolute.standardizedFileURL) : .file(absolute.standardizedFileURL) }

        let appName = appAliases[lower] ?? text
        for folder in appFolders {
            let app = folder.appendingPathComponent(appName.hasSuffix(".app") ? appName : "\(appName).app")
            if exists(app.path).exists { return .app(app) }
        }
        return nil
    }

    nonisolated static func fileExists(_ path: String) -> (exists: Bool, isDirectory: Bool) {
        var dir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &dir)
        return (exists, dir.boolValue)
    }

    nonisolated static let appFolders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                                         NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0) }

    nonisolated static func expandVariables(_ text: String, home: URL) -> String {
        let library = home.appendingPathComponent("Library")
        let values: [String: String] = [
            "USERPROFILE": home.path, "HOMEPATH": home.path, "HOME": home.path,
            "APPDATA": library.appendingPathComponent("Application Support").path,
            "LOCALAPPDATA": library.appendingPathComponent("Application Support").path,
            "TEMP": NSTemporaryDirectory(), "TMP": NSTemporaryDirectory(),
            "PROGRAMFILES": "/Applications", "SYSTEMROOT": "/System", "WINDIR": "/System",
            "SYSTEMDRIVE": "/", "PUBLIC": "/Users/Shared",
        ]
        var result = text
        for (name, value) in values {
            result = result.replacingOccurrences(of: "%\(name)%", with: value, options: .caseInsensitive)
            result = result.replacingOccurrences(of: "$\(name)", with: value)
        }
        return result
    }

    nonisolated static func shellFolder(_ lower: String, home: URL) -> URL? {
        guard lower.hasPrefix("shell:") else { return nil }
        let map: [String: String] = [
            "shell:downloads": "Downloads", "shell:desktop": "Desktop", "shell:documents": "Documents",
            "shell:personal": "Documents", "shell:my pictures": "Pictures", "shell:pictures": "Pictures",
            "shell:my music": "Music", "shell:music": "Music", "shell:my video": "Movies", "shell:videos": "Movies",
            "shell:profile": "", "shell:recyclebinfolder": ".Trash", "shell:appdata": "Library/Application Support",
        ]
        if lower == "shell:programfiles" || lower == "shell:appsfolder" { return URL(fileURLWithPath: "/Applications") }
        guard let relative = map[lower] else { return nil }
        return relative.isEmpty ? home : home.appendingPathComponent(relative)
    }

    /// Enganche en `navigateFromAddress`. `true` = ya está hecho.
    static func handle(_ text: String, in browser: BrowserModel) -> Bool {
        guard WindowsExplorer.isOn(WindowsExplorer.addressBarKey) else { return false }
        let current = HomePage.realFolder(browser.currentURL)
        switch resolve(text, current: current) {
        case .folder(let url)?: browser.navigate(to: url)
        case .file(let url)?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            if let item = FileItem.load(url) { browser.open(item) } else { NSWorkspace.shared.open(url) }
        case .terminal?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            TerminalService.open(at: current)
        case .web(let url)?, .app(let url)?:
            browser.addressText = HomePage.folderOnly(browser.currentURL)?.path ?? ""
            NSWorkspace.shared.open(url)
        case nil: return false
        }
        browser.requestAddressBlur()
        return true
    }
}

// MARK: - Portapapeles del sistema

/// Fork: como en Windows, el portapapeles de archivos es el del sistema: ⌘C en Explorer se pega
/// en el Finder, Mail o WhatsApp, y archivos copiados en otra app se pegan en Explorer.
/// `windows.systemClipboard` apagado = original (portapapeles solo de Explorer).
@MainActor
enum WindowsClipboard {
    static let key = "windows.systemClipboard"
    static let cutType = NSPasteboard.PasteboardType("com.explorer.cut")
    nonisolated(unsafe) static var pasteboard = NSPasteboard.general
    private static var ownChangeCount = -1
    private static var cachedCount = -1
    private static var cachedURLs: [URL] = []

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Explorer copió o cortó: también al portapapeles del sistema.
    static func publish(_ urls: [URL], cut: Bool) {
        guard isOn else { return }
        if urls.isEmpty {
            // Tras pegar lo cortado se vacía, como Windows; solo si sigue siendo lo nuestro.
            if pasteboard.changeCount == ownChangeCount { pasteboard.clearContents(); ownChangeCount = pasteboard.changeCount }
            return
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        if cut { pasteboard.setData(Data(), forType: cutType) }
        ownChangeCount = pasteboard.changeCount
    }

    /// Archivos que otra app puso en el portapapeles después de lo último de Explorer (nil = ninguno).
    static func external() -> [URL]? {
        guard isOn else { return nil }
        let count = pasteboard.changeCount
        guard count != ownChangeCount else { return nil }
        if count != cachedCount {
            cachedCount = count
            cachedURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
        return cachedURLs.isEmpty ? nil : cachedURLs
    }
}

// MARK: - Abrir archivos

/// Fork: «¿Cómo quieres abrir este archivo?» de Windows. Si ninguna app abre una extensión
/// (macOS mostraría un error), se elige una de la lista; con «Usar siempre esta aplicación…»
/// queda como app por defecto de esa extensión (en macOS, como «Abrir siempre con»; si macOS no lo
/// permite, solo en Explorer). `windows.openPrompt` apagado = original.
@MainActor
enum WindowsOpen {
    static let key = "windows.openPrompt"
    static let mapKey = "windows.openWith" // extensión → ruta de la app (solo Explorer)

    /// Sustituible en pruebas: abre `url` con la app.
    static var launcher: (URL, URL) -> Void = { url, app in
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    /// Sustituible en pruebas: (app elegida, usar siempre) o nil.
    static var chooser: (URL, Bool) -> (URL, Bool)? = { url, hasApp in WindowsOpen.prompt(url, hasDefault: hasApp) }
    /// Sustituible en pruebas: hacerla app por defecto en macOS (nunca en pruebas).
    static var systemDefault: (URL, URL) -> Void = { app, url in Task { try? await FileActionService.setDefaultApplication(app, for: url) } }

    static func savedApp(forExtension ext: String, _ defaults: UserDefaults = .standard) -> URL? {
        guard let path = (defaults.dictionary(forKey: mapKey) as? [String: String])?[ext.lowercased()],
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func remember(_ app: URL, forExtension ext: String, _ defaults: UserDefaults = .standard) {
        var map = defaults.dictionary(forKey: mapKey) as? [String: String] ?? [:]
        map[ext.lowercased()] = app.path
        defaults.set(map, forKey: mapKey)
    }

    /// Enganche de `BrowserModel.open`. `true` = ya se ocupó.
    static func open(_ item: FileItem) -> Bool {
        guard UserDefaults.standard.bool(forKey: key), !item.isDirectory else { return false }
        let ext = item.url.pathExtension
        guard !ext.isEmpty else { return false }
        if let app = savedApp(forExtension: ext) { launcher(item.url, app); return true }
        guard NSWorkspace.shared.urlForApplication(toOpen: item.url) == nil else { return false }
        choose(for: item.url, hasDefault: false)
        return true
    }

    /// «Abrir con → Elegir otra aplicación…».
    static func choose(for url: URL, hasDefault: Bool = true) {
        guard let (app, always) = chooser(url, hasDefault) else { return }
        launcher(url, app)
        guard always, !url.pathExtension.isEmpty else { return }
        remember(app, forExtension: url.pathExtension)
        systemDefault(app, url)
    }

    static func prompt(_ url: URL, hasDefault: Bool) -> (URL, Bool)? {
        let alert = NSAlert()
        alert.messageText = String(localized: "How do you want to open “\(url.lastPathComponent)”?")
        alert.informativeText = hasDefault
            ? String(localized: "Choose an app.")
            : String(localized: "No app on this Mac opens “.\(url.pathExtension)” files. Choose one.")
        let suggested = NSWorkspace.shared.urlsForApplications(toOpen: url)
        var apps = suggested + OpenWithPrompt.applications().filter { !suggested.contains($0) }
        apps.insert(OpenWithPrompt.textEdit, at: min(suggested.count, apps.count))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 30, width: 300, height: 26))
        for app in apps {
            let item = NSMenuItem(title: FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""), action: nil, keyEquivalent: "")
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            popup.menu?.addItem(item)
        }
        let always = NSButton(checkboxWithTitle: String(localized: "Always use this app to open .\(url.pathExtension) files"), target: nil, action: nil)
        always.frame = NSRect(x: 0, y: 0, width: 300, height: 22)
        always.isHidden = url.pathExtension.isEmpty
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 58))
        box.addSubview(popup)
        box.addSubview(always)
        alert.accessoryView = box
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runCentered() == .alertFirstButtonReturn, apps.indices.contains(popup.indexOfSelectedItem) else { return nil }
        return (apps[popup.indexOfSelectedItem], always.state == .on)
    }
}
