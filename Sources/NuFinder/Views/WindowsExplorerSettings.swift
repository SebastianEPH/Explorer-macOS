import SwiftUI

/// Fork: Ajustes → Archivos → «Como Windows 11». Cada opción apagada = comportamiento original.
struct WindowsExplorerSection: View {
    @AppStorage(WindowsExplorer.keysKey) private var keys = false
    @AppStorage(WindowsExplorer.backspaceKey) private var backspace = WindowsExplorer.Backspace.off.rawValue
    @AppStorage(WindowsExplorer.gridKeysKey) private var gridKeys = false
    @AppStorage(WindowsExplorer.typeAheadCycleKey) private var typeAhead = false
    @AppStorage(WindowsExplorer.zoomWheelKey) private var zoomWheel = false
    @AppStorage(WindowsExplorer.newItemsInlineKey) private var newInline = false
    @AppStorage(WindowsExplorer.renameStemKey) private var renameStem = false
    @AppStorage(WindowsExplorer.extensionWarningKey) private var extensionWarning = false
    @AppStorage(WindowsExplorer.copyNamesKey) private var copyNames = false
    @AppStorage(WindowsExplorer.selectPastedKey) private var selectPasted = false
    @AppStorage(WindowsExplorer.selectNextAfterDeleteKey) private var selectNext = false
    @AppStorage(WindowsExplorer.selectChildOnUpKey) private var selectChild = false
    @AppStorage(WindowsExplorer.addressBarKey) private var addressBar = false

    private let shortcuts: [(keys: [String], text: LocalizedStringKey)] = [
        (["↩"], "Open the selection (several folders: one tab each)"),
        (["⌘", "↩"], "Open the selected folder in a new tab"),
        (["⌥", "↩"], "Properties (Get Info)"),
        (["F2"], "Rename · Tab while renaming: next item"),
        (["F5"], "Refresh"),
        (["F3"], "Search · also ⌘E"),
        (["F4"], "Address bar · also ⌘L and ⌥D"),
        (["⌥", "←"], "Back · ⌥→ forward · ⌥↑ up one level"),
        (["↖"], "First item · ↘ (End) last item"),
        (["fn", "⌫"], "Delete (to the Trash)"),
        (["⇧", "fn", "⌫"], "Delete permanently, without the Trash (also ⌥⌘⌫)"),
        (["⌘", "⇧", "C"], "Copy as path"),
        (["F11"], "Full screen"),
    ]

    var body: some View {
        Section {
            Toggle(isOn: $keys) {
                Label("Windows keyboard shortcuts", systemImage: "keyboard")
                Text("The keys of the Windows File Explorer, with ⌘ instead of Ctrl and ⌥ instead of Alt. The most visible change: ↩ (Enter) opens, it doesn’t rename; F2 renames. Off: ↩ renames, as on the Mac.")
            }
            SettingsPreviewBox(title: "Preview: keys") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            KeyCapsView(keys: row.keys).frame(width: 110, alignment: .leading)
                            Text(row.text).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .opacity(keys ? 1 : 0.4)
            }
            if !keys { DisabledReason("Turn on “Windows keyboard shortcuts” to use these keys.") }

            Picker(selection: $backspace) {
                Text("Nothing (original)").tag(WindowsExplorer.Backspace.off.rawValue)
                Text("Go back, like Windows").tag(WindowsExplorer.Backspace.back.rawValue)
                Text("Move to the Trash").tag(WindowsExplorer.Backspace.trash.rawValue)
            } label: {
                Label("⌫ key (Backspace)", systemImage: "delete.left")
                Text("On Windows, Backspace goes back to the previous folder and Delete (fn+⌫ on a Mac) deletes. On a Mac laptop the big ⌫ key is the Backspace key. ⌘⌫ always moves to the Trash.")
            }
            SettingsPreviewBox(title: "Preview: pressing ⌫ in “Documents”") {
                HStack(spacing: 10) {
                    KeyCapsView(keys: ["⌫"])
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    switch WindowsExplorer.Backspace(rawValue: backspace) ?? .off {
                    case .off: Text("Nothing happens").font(.caption)
                    case .back: Label("Back to “Home”", systemImage: "chevron.backward").font(.caption)
                    case .trash: Label("Selection to the Trash", systemImage: "trash").font(.caption)
                    }
                }
            }
        } header: { Text("Keyboard") }

        Section {
            Toggle(isOn: $gridKeys) {
                Label("Arrow keys follow the grid", systemImage: "square.grid.3x3")
                Text("In the icon view, ↑ and ↓ move exactly one row (the columns you see) and ⇧ + arrows select a range from where you started, like Windows. Off: ↑/↓ jump a fixed number of items.")
            }
            Toggle(isOn: $typeAhead) {
                Label("Repeat a letter to go through items", systemImage: "character.cursor.ibeam")
                Text("Typing “f” several times goes from one item starting with F to the next, like Windows. Off: always the first one.")
            }
            Toggle(isOn: $zoomWheel) {
                Label("⌘ + scroll wheel changes icon size", systemImage: "plus.magnifyingglass")
                Text("Like Ctrl + wheel on Windows: bigger or smaller icons; past the smallest size it switches to the list and from the list, up, to icons. Off: the wheel only scrolls.")
            }
            Toggle(isOn: $selectChild) {
                Label("Going up selects the folder you came from", systemImage: "arrow.up.square")
                Text("After going up a level (⌘↑, ⌥↑, Back or the path), the folder you were in is selected and scrolled into view. Off: nothing is selected.")
            }
            SettingsPreviewBox(title: "Preview: from “Documents/Invoices” up to “Documents”") {
                HStack(spacing: 14) {
                    ForEach(["Contracts", "Invoices", "Photos"], id: \.self) { name in
                        VStack(spacing: 3) {
                            Image(systemName: "folder.fill").font(.system(size: 24)).foregroundStyle(.blue)
                            Text(LocalizedStringKey(name)).font(.caption2)
                        }
                        .padding(5)
                        .background(selectChild && name == "Invoices" ? Color.accentColor.opacity(0.25) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        } header: { Text("Moving around") }

        Section {
            Toggle(isOn: $newInline) {
                Label("New folder without asking the name", systemImage: "folder.badge.plus")
                Text("⇧⌘N (and “New Folder” in menus) creates “New folder” right away with its name ready to type, like Windows; “New File” creates “New Text Document.txt”. Off: a window asks for the name first.")
            }
            Toggle(isOn: $renameStem) {
                Label("Rename selects the name without the extension", systemImage: "character.textbox")
                Text("When renaming “report.pdf”, only “report” is selected, so typing keeps “.pdf”. Off: the whole name.")
            }
            Toggle(isOn: $extensionWarning) {
                Label("Warn when changing the extension", systemImage: "exclamationmark.triangle")
                Text("Asks before renaming “photo.jpg” to “photo.png”: the file might become unusable. Off: no warning.")
            }
            SettingsPreviewBox(title: "Preview: renaming “report.pdf”") {
                HStack(spacing: 0) {
                    Text(verbatim: "report").padding(.horizontal, 1)
                        .background(Color.accentColor.opacity(0.35))
                    Text(verbatim: ".pdf").padding(.horizontal, 1)
                        .background(renameStem ? .clear : Color.accentColor.opacity(0.35))
                }
                .font(.system(size: 13))
                .padding(4)
                .background(.background, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor))
            }
        } header: { Text("Creating and renaming") }

        Section {
            Toggle(isOn: $copyNames) {
                Label("Copy names like Windows", systemImage: "doc.on.doc")
                Text("Pasting in the same folder makes “photo - Copy.jpg”, “photo - Copy (2).jpg”; “Keep both” in another folder makes “photo (2).jpg”. Off: “photo 2.jpg”, as on the Mac.")
            }
            SettingsPreviewBox(title: "Preview: ⌘C and ⌘V of “photo.jpg” in its folder") {
                HStack(spacing: 6) {
                    Image(systemName: "photo").foregroundStyle(.blue)
                    Text(verbatim: copyNames ? "photo - \(String(localized: "copy-suffix", defaultValue: "Copy")).jpg" : "photo 2.jpg").font(.caption)
                }
            }
            Toggle(isOn: $selectPasted) {
                Label("Select what you paste", systemImage: "checkmark.rectangle.stack")
                Text("After pasting, the new items are selected and scrolled into view. Off: the selection doesn’t change.")
            }
            Toggle(isOn: $selectNext) {
                Label("After deleting, select the next item", systemImage: "arrow.down.to.line")
                Text("Like Windows, the item that takes the place of the deleted one is selected, so you can keep deleting with the keyboard. Off: nothing is selected.")
            }
        } header: { Text("Copying and deleting") }

        Section {
            Toggle(isOn: $addressBar) {
                Label("Address bar like Windows", systemImage: "terminal")
                Text("Besides paths, it understands: “cmd”, “powershell” or “wt” (opens the terminal here), %USERPROFILE%, %APPDATA%, %TEMP%, shell:downloads…, names relative to the current folder (“Invoices”), “\\” as separator, web addresses, a file path (opens the file) and app names (“calc”, “notepad”). Off: only folder paths.")
            }
            SettingsPreviewBox(title: "Preview: what you type → what happens") {
                VStack(alignment: .leading, spacing: 4) {
                    row("cmd", "Terminal in this folder")
                    row("%USERPROFILE%\\Downloads", "Opens Downloads")
                    row("shell:recyclebinfolder", "Opens the Trash")
                    row("calc", "Opens Calculator")
                }
                .opacity(addressBar ? 1 : 0.4)
            }
        } header: { Text("Address bar") }
    }

    private func row(_ typed: String, _ result: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: typed).font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
            Text(result).font(.caption)
        }
    }
}
