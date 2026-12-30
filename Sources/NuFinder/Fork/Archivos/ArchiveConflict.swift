import AppKit
import SwiftUI

/// Fork: «Extraer aquí» cuando la carpeta ya existe (se extrajo antes). El original creaba otra («Fotos - copia») sin
/// decir nada. `archive.existingFolder`: "" = original, "ask" = preguntar (en `mine`), "replace" = sobrescribir siempre.
/// Sobrescribir junta: lo que viene en el comprimido sustituye a lo del mismo nombre y lo demás se queda. Se extrae
/// primero en una carpeta oculta al lado: si falla o se cancela, lo que había no se toca.
enum ArchiveConflict {
    static let key = "archive.existingFolder"

    enum Mode: String { case keepBoth = "", ask, replace }
    static func mode(_ defaults: UserDefaults = .standard) -> Mode { Mode(rawValue: defaults.string(forKey: key) ?? "") ?? .keepBoth }

    enum Choice { case replace, keepBoth, skip }

    struct Step: Equatable {
        let archive: URL
        /// nil = crear una carpeta nueva; si no, la que se sobrescribe.
        let existing: URL?
    }

    static func isFolder(_ url: URL) -> Bool {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    /// Qué se hace con cada comprimido. `ask` recibe la carpeta que ya existe y si quedan más; devuelve la respuesta y
    /// si vale para todas. Dos comprimidos con el mismo nombre no se pisan entre ellos.
    static func plan(_ archives: [URL], in folder: URL, mode: Mode, ask: (URL, Bool) -> (Choice, Bool)) -> [Step] {
        var steps: [Step] = [], used: Set<String> = [], always: Choice?
        for (index, archive) in archives.enumerated() {
            let target = folder.appendingPathComponent(ArchiveFormats.folderName(for: archive), isDirectory: true)
            guard used.insert(target.lastPathComponent.lowercased()).inserted, isFolder(target), mode != .keepBoth else {
                steps.append(Step(archive: archive, existing: nil)); continue
            }
            var choice = always ?? .replace
            if mode == .ask, always == nil {
                let (answer, all) = ask(target, index < archives.count - 1)
                choice = answer
                if all { always = answer }
            }
            switch choice {
            case .replace: steps.append(Step(archive: archive, existing: target))
            case .keepBoth: steps.append(Step(archive: archive, existing: nil))
            case .skip: break
            }
        }
        return steps
    }

    /// Se sustituye en pruebas.
    @MainActor static var ask: (URL, Bool) -> (Choice, Bool) = { target, more in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The folder “\(target.lastPathComponent)” already exists")
        alert.informativeText = String(localized: "Overwrite: files with the same name are replaced by the ones in the archive; everything else in the folder stays. Keep Both: extracts to a new folder.")
        alert.addButton(withTitle: String(localized: "Overwrite"))
        alert.addButton(withTitle: String(localized: "Keep Both"))
        alert.addButton(withTitle: more ? String(localized: "Skip") : String(localized: "Cancel"))
        alert.showsSuppressionButton = more
        alert.suppressionButton?.title = String(localized: "Apply to all")
        NSApp.activate(ignoringOtherApps: true)
        let choice: Choice = switch alert.runCentered() {
        case .alertFirstButtonReturn: .replace
        case .alertSecondButtonReturn: .keepBoth
        default: .skip
        }
        return (choice, more && alert.suppressionButton?.state == .on)
    }

    /// Pasa lo extraído en `temporary` a la carpeta que ya existía.
    nonisolated static func overwrite(_ target: URL, with temporary: URL) throws {
        try QuickTransfer.merge(temporary, into: target, move: true, control: TransferControl()) { _ in }
    }

    /// Selecciona y deja a la vista lo recién creado. Hay que esperar a que la carpeta se vuelva a leer y usar la
    /// dirección de la lista: «…/Fotos» y «…/Fotos/» no son iguales, y con la primera no se marcaba nada.
    @MainActor static func select(_ urls: [URL], in browser: BrowserModel) {
        let paths = Set(urls.map(\.standardizedFileURL.path)), folder = browser.currentURL
        Task {
            for _ in 0..<100 where browser.currentURL == folder {
                let found = browser.items.filter { paths.contains($0.url.standardizedFileURL.path) }.map(\.url)
                if found.count == paths.count {
                    browser.selection = Set(found)
                    if let first = browser.displayedItems.first(where: { browser.selection.contains($0.url) }) { WindowsSelection.reveal(first.url, in: browser) }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// Ajustes → Archivos → Abrir y borrar.
struct ArchiveConflictPicker: View {
    @AppStorage(ArchiveConflict.key) private var mode = ""

    var body: some View {
        Picker(selection: $mode) {
            Text("Ask").tag("ask")
            Text("Overwrite").tag("replace")
            Text("Create another folder (original)").tag("")
        } label: {
            Label("If the extracted folder already exists", systemImage: "folder.badge.questionmark")
            Text("Overwriting replaces files with the same name and keeps the rest of the folder.")
        }
        SettingsPreviewBox(title: "Preview") {
            HStack(spacing: 14) {
                Label { Text(verbatim: "Fotos.zip") } icon: { Image(systemName: "doc.zipper") }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                switch ArchiveConflict.Mode(rawValue: mode) ?? .keepBoth {
                case .ask:
                    Text("Overwrite").padding(.horizontal, 8).padding(.vertical, 3).background(Color.accentColor.opacity(0.3), in: Capsule())
                    Text("Keep Both").padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: Capsule())
                case .replace: folder("Fotos")
                case .keepBoth: folder("Fotos"); folder("Fotos - copia")
                }
            }
            .font(.callout)
        }
    }

    private func folder(_ name: String) -> some View {
        Label { Text(verbatim: name) } icon: { Image(systemName: "folder.fill").foregroundStyle(.tint) }
    }
}
