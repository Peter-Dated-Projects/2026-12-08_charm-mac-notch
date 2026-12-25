import AVFoundation
import Foundation
import XCTest
@testable import Island

@MainActor
enum TestSupport {
    /// Preferences backed by a throwaway suite, removed when the test finishes.
    static func preferences(for testCase: XCTestCase) -> Preferences {
        let suiteName = "island.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        testCase.addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return Preferences(defaults: defaults)
    }

    /// A test or demo environment. Its throwaway Files folder is deleted when the test finishes.
    static func environment(_ arguments: [String], for testCase: XCTestCase) throws -> AppEnvironment {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: arguments, environment: ProcessInfo.processInfo.environment))
        // Files and GIFs share one throwaway folder; test launches never get the real ones.
        let folder = environment.files.directory.deletingLastPathComponent()
        precondition(folder.path.hasPrefix(FileManager.default.temporaryDirectory.path), "tests must use a throwaway folder")
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        // An environment puts its theme where every view reads it; the next test starts from the default again.
        testCase.addTeardownBlock { @MainActor in DesignTokens.theme.palette = ThemePalette(IslandTheme.midnight.dark) }
        return environment
    }

    /// A theme written in code, whether or not this version ships it.
    static func theme(_ id: String) -> IslandTheme {
        IslandTheme.builtIn.first { $0.id == id } ?? .midnight
    }

    /// Puts `module` in the dock, taking the last app out first if the dock is full.
    static func show(_ module: IslandTab, in environment: AppEnvironment) {
        let apps = environment.apps
        if !apps.isOn(module), !apps.canSet(module, on: true), let last = apps.active.last { apps.setOn(last, false) }
        apps.setOn(module, true)
    }

    /// A fresh, empty folder, deleted when the test finishes.
    static func temporaryDirectory(for testCase: XCTestCase) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("island.tests.\(UUID().uuidString)", isDirectory: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A short H.264 video at 30 fps: a sky, a sun crossing it and, with `noisy`, specks that change every frame,
    /// which no GIF compresses well.
    nonisolated static func writeVideo(to url: URL, seconds: Double = 3, width: Int = 640, height: Int = 360, noisy: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sky = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.98, green: 0.62, blue: 0.35, alpha: 1), CGColor(red: 0.2, green: 0.36, blue: 0.75, alpha: 1)] as CFArray, locations: [0, 1])!
        var seed: UInt64 = 7
        for index in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw CocoaError(.fileWriteUnknown)
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            let w = CGFloat(width), h = CGFloat(height), t = CGFloat(index) / CGFloat(seconds * 30)
            context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            context.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.55, alpha: 1))
            context.fillEllipse(in: CGRect(x: w * (0.1 + 0.7 * t), y: h * 0.45, width: h * 0.3, height: h * 0.3))
            context.setFillColor(CGColor(red: 0.12, green: 0.2, blue: 0.16, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.22))
            if noisy {
                for _ in 0..<1500 {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    let x = CGFloat(seed >> 40 & 0xFFFF) / 65535 * w, y = CGFloat(seed >> 20 & 0xFFFF) / 65535 * h
                    context.setFillColor(CGColor(red: CGFloat(seed & 255) / 255, green: CGFloat(seed >> 8 & 255) / 255, blue: CGFloat(seed >> 16 & 255) / 255, alpha: 1))
                    context.fill(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Polls until `condition` holds, for state that settles on another task.
    static func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
