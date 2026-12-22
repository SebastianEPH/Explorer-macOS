import AVFoundation
import AppKit
import Testing
@testable import NuFinder

struct VideoThumbnailsTests {
    private func item(_ name: String) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, isDirectory: false, isSymbolicLink: false, size: 1, modified: nil, created: nil, kind: "")
    }

    @Test func videosAskForThumbnailOnlyWhenOn() {
        #expect(VideoThumbnails.isVideo(item("a.mp4")) && VideoThumbnails.isVideo(item("b.MOV")))
        #expect(!VideoThumbnails.isVideo(item("c.jpg")))
        #expect(!VideoThumbnails.wantsThumbnail(item("a.mp4"), videos: false), "apagado = original")
        #expect(VideoThumbnails.wantsThumbnail(item("a.mp4"), videos: true))
        #expect(VideoThumbnails.wantsThumbnail(item("c.jpg"), videos: false))
        #expect(DefaultSettings.mine[VideoThumbnails.key] as? Bool == true)
    }

    /// Un vídeo real (escrito aquí) → QuickLook devuelve un fotograma.
    @Test func realVideoGetsAFrame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(UUID()).mov")
        try await writeVideo(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = await ThumbnailService.shared.thumbnail(for: url, size: CGSize(width: 128, height: 128), scale: 2)
        #expect(image != nil)
    }

    private func writeVideo(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame * 20), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
