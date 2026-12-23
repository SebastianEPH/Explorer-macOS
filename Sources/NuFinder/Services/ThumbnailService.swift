import AppKit
import QuickLookThumbnailing

final class ThumbnailService: @unchecked Sendable {
    static let shared = ThumbnailService()

    private let cache = NSCache<NSString, NSImage>()

    func clear() { cache.removeAllObjects() } // Fork: `CacheCleanup`
    private let diskKeys = DiskKeyIndex() // Fork
    func clear(under disk: URL) { diskKeys.take(under: disk).forEach { cache.removeObject(forKey: $0) } } // Fork: disco retirado (`DiskCaches`)

    private init() {
        cache.countLimit = MemoryBudget.thumbnailCount // Fork: más miniaturas en RAM (Ajustes → Pestañas)
        cache.totalCostLimit = MemoryBudget.thumbnailBytes
    }

    func thumbnail(for url: URL, size: CGSize, scale: CGFloat) async -> NSImage? {
        let key = "\(url.path)|\(Int(size.width))x\(Int(size.height))@\(scale)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        if let type = FileContentType.recognized(url) { request.contentType = type } // Fork: sin extensión no hay miniatura

        let image: NSImage? = await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.nsImage)
            }
        }

        if let image {
            let cost = max(1, Int(size.width * size.height * scale * scale * 4))
            cache.setObject(image, forKey: key, cost: cost)
            diskKeys.note(key, path: url.path) // Fork
        }
        return image
    }
}
