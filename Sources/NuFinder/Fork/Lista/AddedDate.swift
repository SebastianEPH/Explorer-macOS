import Foundation
import SwiftUI

/// Fork: ordenar por la fecha en que cada elemento entró en la carpeta («Fecha en que se añadió» del Finder).
/// Un archivo descargado, copiado o recibido puede conservar las fechas del original (modificación **y**
/// creación de hace un año), así que por ellas lo recién llegado queda en medio de la lista.
enum AddedDate {
    /// Columna siempre visible. Sin ella, solo se ve mientras se ordena por esta fecha.
    static let columnKey = "list.showsAddedColumn"
    /// Carpetas y archivos juntos al ordenar por esta fecha (apagado = carpetas arriba, como el resto de órdenes).
    static let mixKey = "sort.addedMixesFolders"
    static let migratedKey = "sort.downloadsByAdded"

    static func showsColumn(always: Bool, _ criteria: [SortCriterion]) -> Bool {
        always || criteria.contains { $0.field == .added }
    }

    /// Enganche de `BrowserModel.sort`.
    static func foldersFirst(_ criteria: [SortCriterion], _ defaults: UserDefaults) -> Bool {
        criteria.first?.field != .added || !defaults.bool(forKey: mixKey)
    }

    /// Al elegir esta fecha se empieza por lo más nuevo; al dejarla por Nombre o Tipo, se vuelve a A → Z.
    static func ascending(_ proposed: Bool, choosing field: SortField, from current: SortField?) -> Bool {
        if field == .added, current != .added { return false }
        if current == .added, field == .name || field == .kind { return true }
        return proposed
    }

    /// Una vez (app instalada): Descargas, si ya tenía un orden guardado, pasa a lo último añadido primero.
    static func migrate(_ defaults: UserDefaults, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)
        let key = "folderViewPreference.\(home.appendingPathComponent("Downloads").standardizedFileURL.path)"
        guard let data = defaults.data(forKey: key),
              var view = try? JSONDecoder().decode(FolderViewPreference.self, from: data) else { return }
        view.sortFields = [SortField.added.rawValue]
        view.sortAscending = [false]
        if let data = try? JSONEncoder().encode(view) { defaults.set(data, forKey: key) }
    }
}

/// Ajustes → Archivos → Paneles.
struct AddedDateToggles: View {
    @AppStorage(AddedDate.columnKey) private var column = false
    @AppStorage(AddedDate.mixKey) private var mix = false

    private var rows: [(name: String, folder: Bool, day: LocalizedStringKey)] {
        let file = ("foto.jpg", false, LocalizedStringKey("Today")), folder = ("Videos", true, LocalizedStringKey("Last week"))
        return mix ? [file, folder] : [folder, file]
    }

    var body: some View {
        Toggle(isOn: $column) {
            Label("“Date Added” column always visible", systemImage: "calendar.badge.clock")
            Text("When each item arrived in the folder, even if the file itself is older. Off: the column only appears while sorting by it.")
        }
        Toggle(isOn: $mix) {
            Label("Sorting by Date Added mixes folders and files", systemImage: "arrow.down.doc")
            Text("The newest item comes first, whatever it is. Off: folders always go on top.")
        }
        SettingsPreviewBox(title: "Preview: sorted by Date Added") {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(rows, id: \.name) { row in
                    HStack {
                        Image(systemName: row.folder ? "folder.fill" : "photo").foregroundStyle(Color.accentColor)
                        Text(verbatim: row.name).font(.caption)
                        Spacer()
                        Text(row.day).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .animation(.default, value: mix)
        }
    }
}
