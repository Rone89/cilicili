import Combine
import CoreVideo
import UIKit
import XCTest

@testable import bili

@MainActor
final class PlaybackSnapshotSelectionTests: XCTestCase {
    func testUsableVideoFrameSkipsSurfaceCaptureForBothTransitionPaths() throws {
        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        let player = makePlayer(engine: engine)
        defer { player.stop() }
        let video = image(.white)
        engine.videoFrameImage = video
        engine.surfaceSnapshotImage = image(.red)
        let initialSurfaceReads = engine.surfaceSnapshotImageReadCount
        let initialVideoReads = engine.videoFrameImageReadCount

        let general = try XCTUnwrap(player.makePlaybackTransitionSnapshot())
        let current = try XCTUnwrap(player.makeCurrentVideoFrameTransitionSnapshot())

        XCTAssertTrue(general.image === video)
        XCTAssertTrue(current.image === video)
        XCTAssertTrue(general.isVideoFrame)
        XCTAssertTrue(current.isVideoFrame)
        XCTAssertEqual(engine.videoFrameImageReadCount, initialVideoReads + 2)
        XCTAssertEqual(engine.surfaceSnapshotImageReadCount, initialSurfaceReads,
                       "A usable video frame must not trigger a redundant surface rasterization")
    }

    func testSnapshotViewAlsoSkipsSurfaceCaptureWhenVideoFrameIsUsable() throws {
        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        let player = makePlayer(engine: engine)
        defer { player.stop() }
        let video = image(.white)
        engine.videoFrameImage = video
        engine.surfaceSnapshotImage = image(.red)
        let initialSurfaceReads = engine.surfaceSnapshotImageReadCount

        let snapshot = try XCTUnwrap(player.makeCurrentVideoFrameSnapshotView() as? UIImageView)

        XCTAssertTrue(snapshot.image === video)
        XCTAssertEqual(engine.surfaceSnapshotImageReadCount, initialSurfaceReads)
    }

    func testMissingAndBlackVideoFramesStillFallBackToCurrentSurface() throws {
        for primary in [nil, image(.black)] as [UIImage?] {
            let engine = PlayerLifecycleEngineSpy(isPlaying: false)
            let player = makePlayer(engine: engine)
            defer { player.stop() }
            let surface = image(.white)
            engine.videoFrameImage = primary
            engine.surfaceSnapshotImage = surface
            let initialSurfaceReads = engine.surfaceSnapshotImageReadCount

            let snapshot = try XCTUnwrap(player.makePlaybackTransitionSnapshot())

            XCTAssertTrue(snapshot.image === surface)
            XCTAssertTrue(snapshot.isVideoFrame)
            XCTAssertEqual(engine.surfaceSnapshotImageReadCount, initialSurfaceReads + 1)
        }
    }

    func testUnusableFreshImagesPreserveCachedFallbackAndItsClassification() throws {
        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        let player = makePlayer(engine: engine)
        defer { player.stop() }
        let video = image(.white)
        engine.videoFrameImage = video
        _ = try XCTUnwrap(player.makePlaybackTransitionSnapshot())
        engine.videoFrameImage = nil
        engine.surfaceSnapshotImage = image(.black)

        let snapshot = try XCTUnwrap(player.makeCurrentVideoFrameTransitionSnapshot())

        XCTAssertTrue(snapshot.image === video)
        XCTAssertFalse(snapshot.isVideoFrame,
                       "A remembered image must retain the existing fallback classification")
        XCTAssertNil(player.makeCurrentVisibleSurfaceTransitionSnapshot(),
                     "A black current surface must not be replaced by a cached frame in the visible-surface path")
    }

    func testPixelBufferBlackFrameDetectionAndDownsampling() throws {
        let blackYUV = try makePixelBuffer(
            width: 32,
            height: 32,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            lumaByte: 16
        )
        XCTAssertEqual(AVPlayerHLSBridgeEngine.pixelBufferLooksLikeBlackFrame(blackYUV), true)

        let brightYUV = try makePixelBuffer(
            width: 32,
            height: 32,
            pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            lumaByte: 200
        )
        XCTAssertEqual(AVPlayerHLSBridgeEngine.pixelBufferLooksLikeBlackFrame(brightYUV), false)

        let largeBGRA = try makePixelBuffer(
            width: 1920,
            height: 1080,
            pixelFormat: kCVPixelFormatType_32BGRA,
            bgra: (b: 200, g: 200, r: 200, a: 255)
        )
        XCTAssertEqual(AVPlayerHLSBridgeEngine.pixelBufferLooksLikeBlackFrame(largeBGRA), false)
        let downsampled = try XCTUnwrap(AVPlayerHLSBridgeEngine.makeRecoveryImage(from: largeBGRA))
        XCTAssertLessThanOrEqual(max(downsampled.size.width, downsampled.size.height), 720)
    }

    func testSponsorBlockToggleDoesNotBroadcastRedundantPlayerChangesWhenEmpty() {
        let engine = PlayerLifecycleEngineSpy(isPlaying: false)
        let player = makePlayer(engine: engine)
        defer { player.stop() }

        var changes = 0
        let cancellable = player.objectWillChange.sink { _ in changes += 1 }
        defer { cancellable.cancel() }

        player.setSponsorBlockSegments([], isEnabled: true)
        let afterFirst = changes
        player.setSponsorBlockEnabled(true)
        XCTAssertEqual(changes, afterFirst, "No active segment change should avoid redundant objectWillChange")
    }

    private func makePixelBuffer(
        width: Int,
        height: Int,
        pixelFormat: OSType,
        lumaByte: UInt8 = 16,
        bgra: (b: UInt8, g: UInt8, r: UInt8, a: UInt8) = (0, 0, 0, 255)
    ) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            nil,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if pixelFormat == kCVPixelFormatType_32BGRA {
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let offset = y * bytesPerRow + x * 4
                        ptr[offset] = bgra.b
                        ptr[offset + 1] = bgra.g
                        ptr[offset + 2] = bgra.r
                        ptr[offset + 3] = bgra.a
                    }
                }
            }
        } else {
            if let plane0 = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
                let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                memset(plane0, Int32(lumaByte), bytesPerRow * height)
            }
            if let plane1 = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
                let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
                memset(plane1, 128, bytesPerRow * (height / 2))
            }
        }
        return buffer
    }

    private func makePlayer(engine: PlayerLifecycleEngineSpy) -> PlayerStateViewModel {
        PlayerStateViewModel(videoURL: nil, audioURL: nil,
                             title: "Snapshot selection", referer: "https://www.bilibili.com", engine: engine)
    }

    private func image(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 16, height: 16)
        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
