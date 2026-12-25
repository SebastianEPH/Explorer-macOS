import SwiftUI

/// Fork: avisos, preguntas y hojas del panel derecho (panel dividido). En `ContentView` todos están
/// ligados al panel izquierdo: en el derecho, un error no se veía, y «Nueva carpeta», «Etiquetas»,
/// «Obtener información», «Renombrar varios», las sumas de comprobación… no hacían nada.
/// Se engancha con una línea; son los mismos diálogos, con el modelo del panel derecho.
struct PaneDialogs: ViewModifier {
    let primary: BrowserModel
    @ObservedObject var browser: BrowserModel
    let operations: FileOperationManager
    @State private var newFileName = "Untitled.txt"
    @State private var newFolderName = String(localized: "untitled folder")

    /// Panel derecho de cada ventana (sin retener ninguno).
    @MainActor private static let panes = NSMapTable<BrowserModel, BrowserModel>.weakToWeakObjects()
    @MainActor static func secondary(of primary: BrowserModel) -> BrowserModel? { panes.object(forKey: primary) }

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .onAppear { Self.panes.setObject(browser, forKey: primary) }
                .alert("New File", isPresented: $browser.showsNewFilePrompt) {
                    TextField("File name", text: $newFileName)
                    Button("Cancel", role: .cancel) {}
                    Button("Create") { browser.createFile(named: newFileName); newFileName = "Untitled.txt" }
                } message: { Text("Create an empty file in \(browser.currentURL.lastPathComponent).") }
                .alert("New Folder", isPresented: $browser.showsNewFolderPrompt) {
                    TextField("Folder name", text: $newFolderName)
                    Button("Cancel", role: .cancel) {}
                    Button("Create") { browser.createFolder(named: newFolderName); newFolderName = String(localized: "untitled folder") }
                } message: { Text("Create a folder in \(browser.currentURL.lastPathComponent).") }
                .alert("Tags", isPresented: $browser.showsTagPrompt) {
                    TextField("work, important, red", text: $browser.tagText)
                    Button("Cancel", role: .cancel) {}
                    Button("Apply") { browser.applyTagsFromPrompt() }
                } message: { Text("Enter comma-separated Finder tags. Leave the field empty to remove tags.") }
                .alert("Explorer", isPresented: Binding(get: { browser.errorMessage != nil }, set: { if !$0 { browser.errorMessage = nil } })) {
                    Button("OK") { browser.errorMessage = nil }
                } message: { Text(browser.errorMessage ?? "") }
        }
        .background {
            Color.clear
                .diskInfoSheet(browser)
                .archiveProgressSheet(browser)
                .sheet(isPresented: $browser.showsBatchRenamePrompt) { BatchRenameView().environmentObject(browser) }
                .sheet(isPresented: $browser.showsConnectToServer) { ConnectToServerView().environmentObject(browser) }
                .sheet(isPresented: $browser.showsCommandPalette) {
                    CommandPaletteView().environmentObject(browser).environmentObject(operations)
                }
                .sheet(item: $browser.itemForInfo) { FileInfoView(item: $0).environmentObject(browser) }
                .sheet(isPresented: Binding(get: { browser.detailTitle != nil }, set: { if !$0 { browser.detailTitle = nil } })) { details }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(browser.detailTitle ?? String(localized: "Details")).font(.title2.bold())
                Spacer()
                Button("Done") { browser.detailTitle = nil }.keyboardShortcut(.defaultAction)
            }
            if browser.detailText.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(browser.detailText)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 300)
    }
}
