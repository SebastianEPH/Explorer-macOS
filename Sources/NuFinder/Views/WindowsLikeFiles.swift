import AppKit
import SwiftUI

// MARK: - Cortados atenuados (como Windows)

/// Fork: al cortar (⌘X), el icono de lo cortado se ve atenuado, en todas las ventanas, hasta que se
/// pega o se copia otra cosa, como en el Explorador de Windows. `files.cutDimming` (apagado =
/// original: solo unas tijeras junto al nombre si está seleccionado); `files.cutOpacity` = cuánto.
@MainActor
final class CutState: ObservableObject {
    static let shared = CutState()
    static let key = "files.cutDimming"
    static let opacityKey = "files.cutOpacity"
    static let defaultOpacity = 0.45

    @Published private(set) var urls: Set<URL> = []
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: SharedClipboard.didChange, object: nil, queue: .main) { _ in
            // En la siguiente vuelta: `isCut` se pone justo después de cambiar las rutas.
            DispatchQueue.main.async { MainActor.assumeIsolated { CutState.shared.update() } }
        }
        update()
    }

    func update() {
        let now = SharedClipboard.isCut ? Set(SharedClipboard.urls.map(\.standardizedFileURL)) : []
        if now != urls { urls = now }
    }

    func isCut(_ url: URL) -> Bool { urls.contains(url.standardizedFileURL) }
}

private struct CutDimModifier: ViewModifier {
    let url: URL
    @ObservedObject private var state = CutState.shared
    @AppStorage(CutState.key) private var on = false
    @AppStorage(CutState.opacityKey) private var opacity = CutState.defaultOpacity

    func body(content: Content) -> some View {
        content.opacity(on && state.isCut(url) ? opacity : 1)
    }
}

extension View {
    /// Fork: atenúa el icono si el archivo está cortado.
    func cutDimmed(_ url: URL) -> some View { modifier(CutDimModifier(url: url)) }
}

// MARK: - Copiar al arrastrar con ⇧

/// Fork: al arrastrar, ⌥ copia (original) y, con `drag.copyWithShift`, también ⇧. Mientras se copia,
/// el cursor lleva el «+» verde de macOS; al mover, nada.
enum DragCopy {
    static let shiftKey = "drag.copyWithShift"

    static func isCopy(_ flags: NSEvent.ModifierFlags = NSEvent.modifierFlags,
                       shift: Bool = UserDefaults.standard.bool(forKey: shiftKey)) -> Bool {
        flags.contains(.option) || (shift && flags.contains(.shift))
    }

    /// Fork: como Windows, arrastrar a otro disco copia y dentro del mismo disco mueve
    /// (`drag.copyAcrossDisks`; apagado = original: siempre mueve). ⌘ obliga a mover.
    static let acrossDisksKey = "drag.copyAcrossDisks"

    static func isCopy(_ sources: [URL], to destination: URL?, flags: NSEvent.ModifierFlags = NSEvent.modifierFlags,
                       acrossDisks: Bool = UserDefaults.standard.bool(forKey: acrossDisksKey)) -> Bool {
        if isCopy(flags) { return true }
        guard acrossDisks, !flags.contains(.command), let destination, !sources.isEmpty else { return false }
        let target = volume(of: destination)
        return sources.prefix(20).contains { volume(of: $0).map { $0 != target } ?? false }
    }

    static func volume(of url: URL) -> String? {
        guard let value = try? url.resourceValues(forKeys: [.volumeURLKey]).volume else { return nil }
        return value.standardizedFileURL.path
    }
}

// MARK: - Ajustes

struct WindowsLikeFilesSection: View {
    @AppStorage(CutState.key) private var dim = false
    @AppStorage(CutState.opacityKey) private var opacity = CutState.defaultOpacity
    @AppStorage(DragCopy.shiftKey) private var shiftCopies = false
    @AppStorage(DragCopy.acrossDisksKey) private var acrossDisks = false

    var body: some View {
        Section {
            Toggle(isOn: $dim) {
                Label("Dim cut items", systemImage: "scissors")
                Text("After “Cut” (⌘X), the icons of what you cut look faded in every window until you paste them or copy something else, like in Windows. Off: as before, only small scissors next to the name when it is selected.")
            }
            HStack {
                Label("How faded", systemImage: "circle.lefthalf.filled")
                Slider(value: $opacity, in: 0.15...0.8)
                Text(verbatim: "\(Int((1 - opacity) * 100)) %").monospacedDigit().foregroundStyle(.secondary)
            }
            .disabled(!dim)
            if !dim { DisabledReason("Turn on “Dim cut items” to choose how faded they look.") }
            SettingsPreviewBox(title: "Preview: “informe.pdf” cut") {
                HStack(spacing: 18) {
                    previewIcon("folder.fill", "Fotos", faded: false)
                    previewIcon("doc.richtext.fill", "informe.pdf", faded: dim)
                    previewIcon("doc.fill", "notas.txt", faded: false)
                }
            }
        } header: { Text("Cut") }

        Section {
            Toggle(isOn: $shiftCopies) {
                Label("Copy when dragging with ⇧", systemImage: "plus.circle.fill")
                Text("Hold ⇧ (Shift) while dragging to copy instead of move; the pointer shows a green “+”. ⌥ (Option) also copies. Off: only ⌥ copies, as before.")
            }
            Toggle(isOn: $acrossDisks) {
                Label("Dragging to another disk copies", systemImage: "externaldrive.badge.plus")
                Text("Like Windows: dragging to a different disk (a USB drive, another partition) copies and leaves the original; inside the same disk it moves. Hold ⌘ to move anyway. Off: dragging always moves.")
            }
            SettingsPreviewBox(title: "Preview: the pointer while dragging") {
                HStack(spacing: 24) {
                    pointer(badge: false, label: "Move")
                    pointer(badge: true, label: shiftCopies ? "⇧ or ⌥: Copy" : "⌥: Copy")
                }
            }
        } header: { Text("Drag and drop") }
    }

    private func previewIcon(_ symbol: String, _ name: String, faded: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.blue)
                .opacity(faded ? opacity : 1)
            Text(verbatim: name).font(.caption2)
        }
    }

    private func pointer(badge: Bool, label: LocalizedStringKey) -> some View {
        VStack(spacing: 3) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "cursorarrow").font(.system(size: 22))
                if badge {
                    Image(systemName: "plus.circle.fill").font(.system(size: 12))
                        .foregroundStyle(.white, .green).offset(x: 8, y: 6)
                }
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
