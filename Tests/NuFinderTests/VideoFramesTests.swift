import AVFoundation
import AppKit
import Testing
@testable import NuFinder

struct VideoFramesTests {
    @Test func attemptsGoForwardFromThePercent() {
        #expect(VideoFrames.attempts(percent: 10) == [0.1, 0.25, 0.4])
        #expect(VideoFrames.attempts(percent: 90).allSatisfy { $0 <= 0.95 })
        #expect(DefaultSettings.mine[VideoFrames.modeKey] as? String == "percent")
        #expect(UserDefaults(suiteName: TestDefaults.name("VF"))!.string(forKey: VideoFrames.modeKey) == nil, "sin tocar = como macOS")
    }

    /// Vídeo de 20 s negro los primeros 4 s (como una intro): al 10 % (2 s) sale negro → se salta y
    /// la miniatura es un fotograma con imagen.
    @Test func skipsBlackIntro() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intro-\(UUID()).mov")
        try await writeVideo(to: url, seconds: 20) { $0 < 4 ? 0 : 200 }
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try #require(await VideoFrames.frame(for: url, pixels: 128, percent: 10))
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(VideoFrames.brightness(cg) > 0.5)
    }

    /// El fotograma es el del % elegido: vídeo que se aclara con el tiempo.
    @Test func usesTheChosenPercent() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ramp-\(UUID()).mov")
        try await writeVideo(to: url, seconds: 20) { UInt8(40 + $0 * 10) }
        defer { try? FileManager.default.removeItem(at: url) }
        let early = try #require(await VideoFrames.frame(for: url, pixels: 64, percent: 10)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let late = try #require(await VideoFrames.frame(for: url, pixels: 64, percent: 80)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(VideoFrames.brightness(late) > VideoFrames.brightness(early) + 0.2)
    }

    private func writeVideo(to url: URL, seconds: Int, level: (Int) -> UInt8) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for second in 0..<seconds {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 90, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(level(second)), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
    }
}
