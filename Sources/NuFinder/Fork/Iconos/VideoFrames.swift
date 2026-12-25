import AVFoundation
import AppKit
import SwiftUI

/// Fork: miniatura de vídeo como Windows. 1) la carátula guardada en el vídeo, si la tiene;
/// 2) si no, el fotograma a un % de la duración (10 % por defecto); si sale casi negro, prueba más adelante.
/// Se guardan en memoria (`NSCache`, macOS la vacía si pide memoria).
/// `files.videoFrameMode` = "quicklook" (o sin poner: lo que elija macOS) / "percent".
enum VideoFrames {
    static let modeKey = "files.videoFrameMode"
    static let percentKey = "files.videoFramePercent"

    static var usesPercent: Bool { UserDefaults.standard.string(forKey: modeKey) == "percent" }
    static var percent: Int {
        let value = UserDefaults.standard.integer(forKey: percentKey)
        return value == 0 ? 10 : min(90, max(1, value))
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()

    static func clear() { cache.removeAllObjects() }
    private static let diskKeys = DiskKeyIndex()
    /// Suelta lo guardado de un disco que se retira (`DiskCaches`).
    static func clear(under disk: URL) { diskKeys.take(under: disk).forEach { cache.removeObject(forKey: $0) } }

    /// Momentos que se prueban (en fracción de la duración): el elegido y, si sale negro, más adelante.
    nonisolated static func attempts(percent: Int) -> [Double] {
        let first = Double(percent) / 100
        return [first, first + 0.15, first + 0.3].map { min($0, 0.95) }
    }

    /// Brillo medio (0–1) de una imagen, reducida a 8×8.
    nonisolated static func brightness(_ image: CGImage) -> Double {
        var pixels = [UInt8](repeating: 0, count: 8 * 8 * 4)
        guard let context = CGContext(data: &pixels, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 1 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.299 * Double(pixels[i]) + 0.587 * Double(pixels[i + 1]) + 0.114 * Double(pixels[i + 2])
        }
        return total / (64 * 255)
    }

    @MainActor
    static func thumbnail(for item: FileItem, size: CGFloat) async -> NSImage? {
        guard usesPercent, VideoThumbnails.isVideo(item) else { return nil }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        return await frame(for: item.url, pixels: size * scale, percent: percent)
    }

    nonisolated static func frame(for url: URL, pixels: CGFloat, percent: Int) async -> NSImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(modified)|\(Int(pixels))|\(percent)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let asset = AVURLAsset(url: url)
        var result: CGImage?
        // 1) Carátula guardada en el archivo
        if let items = try? await asset.load(.commonMetadata),
           let art = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
           let data = try? await art.load(.dataValue), let image = NSImage(data: data),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            result = cg
        }
        // 2) Fotograma al % de la duración; si es casi negro, más adelante
        if result == nil, let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: pixels, height: pixels)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
            for fraction in attempts(percent: percent) {
                let time = CMTime(seconds: duration.seconds * fraction, preferredTimescale: 600)
                guard let image = try? await generator.image(at: time).image else { continue }
                if result == nil { result = image }
                if brightness(image) > 0.08 { result = image; break }
            }
        }
        guard let result else { return nil }
        let image = NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
        cache.setObject(image, forKey: key, cost: result.width * result.height * 4)
        diskKeys.note(key, path: url.path)
        return image
    }
}

/// Ajustes → Archivos → Iconos y selección → Vídeos: qué fotograma se usa.
struct VideoFrameSettings: View {
    @AppStorage(VideoFrames.modeKey) private var mode = "quicklook"
    @AppStorage(VideoFrames.percentKey) private var percent = 10

    var body: some View {
        Picker(selection: $mode) {
            Text("Like macOS (Quick Look)").tag("quicklook")
            Text("Like Windows (part of the way in)").tag("percent")
        } label: {
            Label("Which frame", systemImage: "film.stack")
            Text("Like Windows: the cover saved in the video if it has one; if not, the frame at a point of the video, skipping black frames. Like macOS: the frame macOS picks, usually from the start (as before).")
        }
        if mode == "percent" {
            VStack(alignment: .leading, spacing: 6) {
                Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0) }), in: 1...90, step: 1) {
                    Label("Frame position: \(percent) %", systemImage: "timeline.selection")
                }
                // Vista previa: la barra del vídeo con la marca donde se toma el fotograma.
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 6)
                        Capsule().fill(Color.accentColor.opacity(0.5)).frame(width: geo.size.width * Double(percent) / 100, height: 6)
                        Image(systemName: "photo.fill").foregroundStyle(Color.accentColor)
                            .offset(x: geo.size.width * Double(percent) / 100 - 8, y: -14)
                    }
                }
                .frame(height: 30)
                .accessibilityHidden(true)
                Text("Windows uses about 10 %: far enough in to skip black screens and opening logos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
