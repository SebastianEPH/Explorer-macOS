import SwiftUI

/// Fork: Ajustes → Archivos → Abrir y borrar → «Reemplazar como en Windows» (`QuickTransfer.windowsReplaceKey`).
struct WindowsReplaceToggle: View {
    @AppStorage(QuickTransfer.windowsReplaceKey) private var on = false

    var body: some View {
        Toggle(isOn: $on) {
            Label("Replace like Windows", systemImage: "arrow.triangle.merge")
            Text("When you move or copy a folder onto one with the same name and choose “Replace”, both folders are joined: files with the same name are replaced and the rest stay. Nothing goes to the Trash, so no space is lost and nothing is duplicated. Off: the whole folder at the destination goes to the Trash of that disk (it keeps taking space), as before.")
        }
        SettingsPreviewBox(title: "Preview: moving “Photos” onto “Photos”") {
            HStack(alignment: .top, spacing: 14) {
                column("Photos", ["a.jpg", "b.jpg"], tint: .blue)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 2)
                column("Photos", ["b.jpg", "c.jpg"], tint: .secondary)
                Image(systemName: "equal").foregroundStyle(.secondary).padding(.top, 2)
                if on {
                    column("Photos", ["a.jpg", "b.jpg ↻", "c.jpg"], tint: .green)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        column("Photos", ["a.jpg", "b.jpg"], tint: .blue)
                        Label("Trash: Photos (b.jpg, c.jpg)", systemImage: "trash")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func column(_ title: LocalizedStringKey, _ files: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: "folder.fill").font(.caption.bold()).foregroundStyle(tint)
            ForEach(files, id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary).padding(.leading, 14) }
        }
    }
}
