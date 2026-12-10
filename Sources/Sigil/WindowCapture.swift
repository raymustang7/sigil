import CoreGraphics
import ScreenCaptureKit

/// Pictures of windows, through ScreenCaptureKit. Needs Screen Recording permission.
/// Images are handed back in memory only; nothing here writes them to disk or to the log.
enum WindowCapture {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS to show its Screen Recording prompt (shown once; later calls do nothing
    /// visible, and the user grants access in System Settings).
    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    /// Captures each window scaled to at most `maxPixelHeight`, keeping its shape. Windows that
    /// cannot be captured (closed meanwhile, permission missing) are simply absent.
    static func capture(windowIDs: [CGWindowID], maxPixelHeight: Int) async -> [CGWindowID: CGImage] {
        guard !windowIDs.isEmpty, maxPixelHeight > 0,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return [:] }

        let wanted = Set(windowIDs)
        let targets = content.windows.filter { wanted.contains($0.windowID) }

        return await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            for window in targets {
                group.addTask {
                    let frame = window.frame
                    guard frame.width >= 1, frame.height >= 1 else { return (window.windowID, nil) }
                    let scale = min(1, CGFloat(maxPixelHeight) / frame.height)
                    let configuration = SCStreamConfiguration()
                    configuration.width = max(1, Int(frame.width * scale))
                    configuration.height = max(1, Int(frame.height * scale))
                    configuration.showsCursor = false
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    let image = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: configuration
                    )
                    return (window.windowID, image)
                }
            }
            var images: [CGWindowID: CGImage] = [:]
            for await (id, image) in group {
                if let image { images[id] = image }
            }
            return images
        }
    }
}

/// Cheap "did this picture change?" check: each image is reduced to a small grayscale
/// signature, and two signatures differ when their average per-pixel gap exceeds the noise
/// threshold.
enum ImageDiff {
    /// A signature is `side × side` grayscale bytes.
    static let side = 16
    /// Mean absolute difference per byte above which two signatures count as different.
    static let noiseThreshold = 2.0

    static func signature(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    static func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        guard !a.isEmpty else { return false }
        var total = 0
        for index in a.indices {
            total += abs(Int(a[index]) - Int(b[index]))
        }
        return Double(total) / Double(a.count) > noiseThreshold
    }
}
