import SwiftUI
import UniformTypeIdentifiers

/// Fork: la columna «Tipo» solo decía la descripción de macOS («Paquete de instalador plano»), que no
/// dice qué archivo es. Ahora puede empezar por la extensión: «.pkg · Paquete de instalador plano» o solo «.pkg».
/// `files.kindColumn` = "description" (o sin poner: original) / "both" / "extension". Las carpetas y los
/// archivos sin extensión siguen con la descripción.
enum KindColumn {
    static let key = "files.kindColumn"

    nonisolated static func text(name: String, kind: String, isDirectory: Bool, mode: String?) -> String {
        let ext = (name as NSString).pathExtension
        guard !isDirectory, !ext.isEmpty, let mode, mode != "description" else { return kind }
        let dotted = ext.lowercased() // sin el punto (lo pidió el usuario)
        return mode == "extension" || kind.isEmpty ? dotted : "\(dotted) · \(kind)"
    }

    /// Ancho de la columna: con solo la extensión basta con que quepa entera la palabra «Carpeta» (en el
    /// idioma que sea) y el resto es para el nombre. Con la descripción, el del original (90/130).
    /// Con solo la extensión el ancho tiene tope: si no, la tabla recordaba el ancho anterior y seguía ancha.
    nonisolated static func width(mode: String?, folder: String = folderWord) -> (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        guard mode == "extension" else { return (90, 130, nil) }
        let fits = ceil((folder as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width) + 14
        return (fits, fits, fits) // fijo: con margen para crecer, la tabla lo estiraba hasta el máximo
    }

    nonisolated static var folderWord: String { UTType.folder.localizedDescription?.capitalized ?? "Folder" }

    static func width(defaults: UserDefaults = .standard) -> (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        width(mode: defaults.string(forKey: key))
    }

    static func text(for item: FileItem, defaults: UserDefaults = .standard) -> String {
        text(name: item.name, kind: item.kind, isDirectory: item.isDirectory, mode: defaults.string(forKey: key))
    }
}

/// Columna «Tamaño»: el original reservaba más de lo que ocupa «299.2 MB». `files.narrowSizeColumn`.
enum SizeColumn {
    static let key = "files.narrowSizeColumn"
    nonisolated static func width(narrow: Bool) -> (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        narrow ? (70, 74, 84) : (70, 90, nil)
    }
    static var current: (min: CGFloat, ideal: CGFloat, max: CGFloat?) { width(narrow: UserDefaults.standard.bool(forKey: key)) }
}

/// Ajustes → Archivos → Paneles.
struct KindColumnSection: View {
    @AppStorage(KindColumn.key) private var mode = "description"
    @AppStorage(SizeColumn.key) private var narrowSize = false

    var body: some View {
        Section("“Kind” Column") {
            Picker(selection: $mode) {
                Text("Extension, then description").tag("both")
                Text("Only the extension").tag("extension")
                Text("Only the description").tag("description")
            } label: {
                Label("What “Kind” shows", systemImage: "textformat")
                Text("Starting with the extension (pkg, zip, mp4) tells you right away what each file is. “Only the description” is the original.")
            }
            Toggle(isOn: $narrowSize) {
                Label("Narrow “Size” column", systemImage: "arrow.right.and.line.vertical.and.arrow.left")
            }
            VStack(alignment: .leading, spacing: 3) { // vista previa
                ForEach([("juego.pkg", "Paquete de instalador plano"), ("fotos.zip", "Archivo ZIP"), ("Documentos", "Carpeta")], id: \.0) { name, kind in
                    HStack {
                        Text(verbatim: name).frame(width: 110, alignment: .leading)
                        Text(verbatim: KindColumn.text(name: name, kind: kind, isDirectory: !name.contains("."), mode: mode)).foregroundStyle(.secondary)
                            .frame(width: mode == "extension" ? 60 : 170, alignment: .leading).lineLimit(1)
                        Text(verbatim: "299.2 MB").frame(width: narrowSize ? 62 : 90, alignment: .trailing).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
        }
    }
}
