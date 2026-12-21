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

/// The preview each window showed the last time the switcher was open, kept in memory only.
/// The next opening shows these at once and swaps in fresh captures a moment later, instead of
/// showing bare app icons while the captures are taken.
struct PreviewCache {
    private var images: [CGWindowID: CGImage] = [:]

    mutating func store(_ fresh: [CGWindowID: CGImage]) {
        images.merge(fresh) { _, new in new }
    }

    func preview(for id: CGWindowID) -> CGImage? {
        images[id]
    }

    /// Forget windows that are gone, so closed windows do not pile up.
    mutating func prune(live: Set<CGWindowID>) {
        images = images.filter { live.contains($0.key) }
    }
}

/// Decides when a round of preview captures may start, so that holding or tapping the
/// switcher's modifiers does not queue captures on top of each other.
struct CapturePacing {
    /// Shortest pause between the end of one round and the start of the next.
    static let minimumGap: TimeInterval = 0.5
    /// How long finished previews count as current; the switcher does not capture again if it
    /// opens within this time.
    static let freshFor: TimeInterval = 1.0
    /// A round that has not reported back after this long is treated as lost.
    static let giveUpAfter: TimeInterval = 3.0

    private var startedAt: TimeInterval?
    private var finishedAt: TimeInterval?

    private func isCapturing(now: TimeInterval) -> Bool {
        guard let startedAt else { return false }
        return now - startedAt < Self.giveUpAfter
    }

    /// Returns `true` if a round may start now, and records that it has.
    mutating func begin(now: TimeInterval) -> Bool {
        if isCapturing(now: now) { return false }
        if let finishedAt, now - finishedAt < Self.minimumGap { return false }
        startedAt = now
        return true
    }

    mutating func finish(now: TimeInterval) {
        startedAt = nil
        finishedAt = now
    }

    /// Previews are being captured right now, or were a moment ago.
    func isFresh(now: TimeInterval) -> Bool {
        if isCapturing(now: now) { return true }
        if let finishedAt { return now - finishedAt < Self.freshFor }
        return false
    }
}

/// Timing of the fade from a tile's skeleton placeholder to its real preview.
enum SkeletonReveal {
    static let duration: TimeInterval = 0.22

    /// 0 (skeleton only) to 1 (preview only), easing out.
    static func progress(elapsed: TimeInterval) -> CGFloat {
        let linear = min(max(elapsed / duration, 0), 1)
        return CGFloat(1 - pow(1 - linear, 3))
    }
}
