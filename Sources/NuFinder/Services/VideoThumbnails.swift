import SwiftUI
import UniformTypeIdentifiers

/// Fork: miniaturas de vídeo. El original solo pedía miniatura para imágenes (`item.isImage`), así que
/// los vídeos salían con el icono genérico «MP4». QuickLook ya sabe sacar un fotograma de vídeo:
/// basta con pedírselo. Se dibuja entero (sin recortar el 16:9 a cuadrado) y con un ▶ pequeño.
/// `files.videoThumbnails` apagado = original (icono genérico).
enum VideoThumbnails {
    static let key = "files.videoThumbnails"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static func isVideo(_ item: FileItem) -> Bool {
        guard !item.isDirectory else { return false }
        if let type = item.contentType { return type.conforms(to: .movie) }
        return UTType(filenameExtension: item.url.pathExtension)?.conforms(to: .movie) == true
    }

    /// ¿Se pide miniatura? Imágenes siempre (original); vídeos si está encendido.
    static func wantsThumbnail(_ item: FileItem, videos: Bool = isOn) -> Bool {
        item.isImage || (videos && isVideo(item))
    }
}

/// Ajustes → Archivos → Iconos y selección.
struct VideoThumbnailsSection: View {
    @AppStorage(VideoThumbnails.key) private var enabled = false

    var body: some View {
        Section("Videos") {
            HStack(spacing: 30) {
                preview(on: false).opacity(enabled ? 0.4 : 1)
                preview(on: true).opacity(enabled ? 1 : 0.4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityHidden(true)
            Toggle(isOn: $enabled) {
                Label("Show a frame of each video as its icon", systemImage: "film")
                Text("Videos show a picture from the video with a small play mark, like photos. Off: videos show the generic file icon, as before.")
            }
            if enabled { VideoFrameSettings() } // Fork: qué fotograma
        }
    }

    private func preview(on: Bool) -> some View {
        VStack(spacing: 4) {
            ZStack {
                if on {
                    LinearGradient(colors: [.orange, .purple], startPoint: .top, endPoint: .bottom)
                        .frame(width: 64, height: 36).clipShape(RoundedRectangle(cornerRadius: 4))
                    Image(systemName: "play.circle.fill").foregroundStyle(.white)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(for: .mpeg4Movie)).resizable().frame(width: 48, height: 48)
                }
            }
            .frame(width: 64, height: 52)
            Text(verbatim: "video.mp4").font(.caption2)
        }
    }
}
