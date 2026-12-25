import AppKit
import SwiftUI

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
        let rows = Dictionary(grouping: items.compactMap { frames[$0.url]?.minY }) { ($0 / 8).rounded() }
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

    /// Posición de cada elemento a la vista.
    static func shown(in browser: BrowserModel) -> [URL: CGRect] { shownFrames.object(forKey: browser)?.value ?? [:] }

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
