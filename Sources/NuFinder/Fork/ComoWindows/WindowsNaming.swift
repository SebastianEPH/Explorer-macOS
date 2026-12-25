import AppKit
import SwiftUI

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
