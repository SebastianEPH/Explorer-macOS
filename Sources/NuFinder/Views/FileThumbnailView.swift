import SwiftUI

struct FileThumbnailView: View {
    let item: FileItem
    let size: CGFloat

    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let thumbnail {
                if VideoThumbnails.isVideo(item) { // Fork: vídeo entero, con ▶
                    Image(nsImage: thumbnail).resizable().scaledToFit()
                        .overlay { Image(systemName: "play.circle.fill").font(.system(size: max(10, size * 0.22))).foregroundStyle(.white.opacity(0.9)).shadow(radius: 2) }
                } else {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                }
            } else {
                Image(nsImage: IconCache.icon(for: item, size: size)) // Fork: icono ya dibujado (fluidez)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .cutDimmed(item.url) // Fork: lo cortado se ve atenuado (como Windows)
        .clipShape(RoundedRectangle(cornerRadius: max(2, size * 0.09)))
        .task(id: item.url) {
            thumbnail = nil
            guard VideoThumbnails.wantsThumbnail(item) else { return } // Fork: también vídeos
            if let frame = await VideoFrames.thumbnail(for: item, size: size) { thumbnail = frame; return } // Fork: fotograma como Windows
            thumbnail = await ThumbnailService.shared.thumbnail(
                for: item.url,
                size: CGSize(width: size, height: size),
                scale: NSScreen.main?.backingScaleFactor ?? 2
            )
        }
    }
}
