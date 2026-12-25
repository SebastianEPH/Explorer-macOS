import SwiftUI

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

    /// Ancho de la columna: con solo la extensión («pkg», «Carpeta») basta poco y el resto es para el nombre.
    /// Con la descripción, el del original (90/130).
    /// Con solo la extensión el ancho tiene tope: si no, la tabla recordaba el ancho anterior y seguía ancha.
    nonisolated static func width(mode: String?) -> (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        mode == "extension" ? (36, 44, 70) : (90, 130, nil)
    }

    static func width(defaults: UserDefaults = .standard) -> (min: CGFloat, ideal: CGFloat, max: CGFloat?) {
        width(mode: defaults.string(forKey: key))
    }

    static func text(for item: FileItem, defaults: UserDefaults = .standard) -> String {
        text(name: item.name, kind: item.kind, isDirectory: item.isDirectory, mode: defaults.string(forKey: key))
    }
}

/// Ajustes → Archivos → Paneles.
struct KindColumnSection: View {
    @AppStorage(KindColumn.key) private var mode = "description"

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
            VStack(alignment: .leading, spacing: 3) { // vista previa
                ForEach([("juego.pkg", "Paquete de instalador plano"), ("fotos.zip", "Archivo ZIP"), ("Documentos", "Carpeta")], id: \.0) { name, kind in
                    HStack {
                        Text(verbatim: name).frame(width: 110, alignment: .leading)
                        Text(verbatim: KindColumn.text(name: name, kind: kind, isDirectory: !name.contains("."), mode: mode)).foregroundStyle(.secondary)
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
