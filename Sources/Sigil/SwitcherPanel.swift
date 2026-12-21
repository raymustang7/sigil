import AppKit

/// Everything the panel needs to draw one window tile.
struct SwitcherTile {
    let id: CGWindowID
    let label: String
    /// The window's title, or the app's name when the window has none.
    let title: String
    let appIcon: NSImage?
    var preview: CGImage?
    let part: WindowPart
    let audio: Bool
    let activity: Bool
}

/// Owns the window switcher's glass panel. Like the hint overlay it never becomes key and
/// ignores the mouse: typing is captured by the global `InputTap`.
final class SwitcherPanelController {
    private var panel: NSPanel?
    private var tint: NSPanel?
    private var effectView: NSVisualEffectView?
    private var gridView: SwitcherGridView?
    private var noticeView: SwitcherNoticeView?

    /// How dark the main display is tinted behind the panel.
    private let tintAlpha: CGFloat = 0.12
    private let cornerRadius: CGFloat = 16

    func show(tiles: [SwitcherTile], layout: SwitcherGridLayout.Result, typed: String, on screen: NSScreen) {
        ensureWindows()
        guard let panel, let effectView, let gridView else { return }
        noticeView?.isHidden = true
        gridView.isHidden = false
        gridView.update(tiles: tiles, layout: layout, typed: typed)
        place(panel, size: layout.panelSize, on: screen)
        gridView.frame = effectView.bounds
        present(on: screen)
    }

    /// Dims the tiles whose label no longer matches what has been typed.
    func setTyped(_ typed: String) {
        gridView?.setTyped(typed)
    }

    func setPreview(_ image: CGImage, for id: CGWindowID) {
        gridView?.setPreview(image, for: id)
    }

    func showPermissionNotice(on screen: NSScreen) {
        ensureWindows()
        guard let panel, let effectView, let noticeView else { return }
        gridView?.isHidden = true
        noticeView.isHidden = false
        place(panel, size: SwitcherNoticeView.size, on: screen)
        noticeView.frame = effectView.bounds
        present(on: screen)
    }

    /// The panel's frame on screen while it is showing.
    var visibleFrame: CGRect? {
        guard let panel, panel.isVisible else { return nil }
        return panel.frame
    }

    func hide() {
        panel?.orderOut(nil)
        tint?.orderOut(nil)
        gridView?.update(tiles: [], layout: SwitcherGridLayout.layout(aspects: [], displaySize: .zero), typed: "")
    }

    // MARK: - Windows

    private func present(on screen: NSScreen) {
        tint?.setFrame(screen.frame, display: true)
        tint?.orderFrontRegardless()
        panel?.orderFrontRegardless()
        // The panel changes size between openings; the shadow must be redrawn for the new shape.
        panel?.invalidateShadow()
    }

    /// Centred on the usable area of `screen`.
    private func place(_ window: NSWindow, size: CGSize, on screen: NSScreen) {
        let area = screen.visibleFrame
        let origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        window.setFrame(CGRect(origin: origin, size: size).integral, display: true)
    }

    private func makePanel(shadow: Bool) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = shadow
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func ensureWindows() {
        guard panel == nil else { return }

        let tint = makePanel(shadow: false)
        tint.backgroundColor = NSColor.black.withAlphaComponent(tintAlpha)
        self.tint = tint

        let panel = makePanel(shadow: true)
        // Frosted glass: blurs whatever is behind the panel, light and translucent.
        let effect = NSVisualEffectView(frame: .zero)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = GlassMask.roundedRect(radius: cornerRadius)
        effect.autoresizingMask = [.width, .height]
        panel.contentView = effect

        let grid = SwitcherGridView(frame: .zero)
        grid.autoresizingMask = [.width, .height]
        effect.addSubview(grid)

        let notice = SwitcherNoticeView(frame: .zero)
        notice.autoresizingMask = [.width, .height]
        notice.isHidden = true
        effect.addSubview(notice)

        self.panel = panel
        self.effectView = effect
        self.gridView = grid
        self.noticeView = notice
    }
}

/// Draws the tiles: a title line (app icon, title, activity markers) above each preview, and the
/// hint label on the preview's top-left corner.
final class SwitcherGridView: NSView {
    private var tiles: [SwitcherTile] = []
    private var layout = SwitcherGridLayout.layout(aspects: [], displaySize: .zero)
    private var typed = ""

    private let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private let noteFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    private let emptyFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    private let markerFont = NSFont.systemFont(ofSize: 12, weight: .bold)
    private let labelFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
    private let iconSize: CGFloat = 16
    private let previewRadius: CGFloat = 6
    /// Opacity of the previews of windows hidden behind others.
    private let coveredOpacity: CGFloat = 0.72
    /// Opacity of tiles ruled out by what has been typed so far.
    private let unmatchedOpacity: CGFloat = 0.3

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// When each tile's first preview arrived; drives the fade from skeleton to preview.
    private var revealStarted: [CGWindowID: CFTimeInterval] = [:]
    private var revealTimer: Timer?

    func update(tiles: [SwitcherTile], layout: SwitcherGridLayout.Result, typed: String) {
        self.tiles = tiles
        self.layout = layout
        self.typed = typed
        revealStarted.removeAll()
        stopRevealTimer()
        needsDisplay = true
    }

    func setTyped(_ typed: String) {
        self.typed = typed
        needsDisplay = true
    }

    func setPreview(_ image: CGImage, for id: CGWindowID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        // A tile that was showing its skeleton fades to the picture; one that already had a
        // picture just swaps to the newer one.
        if tiles[index].preview == nil {
            revealStarted[id] = CACurrentMediaTime()
            startRevealTimer()
        }
        tiles[index].preview = image
        needsDisplay = true
    }

    private func startRevealTimer() {
        guard revealTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = CACurrentMediaTime()
            self.revealStarted = self.revealStarted.filter { now - $0.value < SkeletonReveal.duration }
            if self.revealStarted.isEmpty { self.stopRevealTimer() }
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        revealTimer = timer
    }

    private func stopRevealTimer() {
        revealTimer?.invalidate()
        revealTimer = nil
    }

    /// 1 once a tile's picture is fully shown; below 1 while it fades in over the skeleton.
    private func revealProgress(for id: CGWindowID) -> CGFloat {
        guard let started = revealStarted[id] else { return 1 }
        return SkeletonReveal.progress(elapsed: CACurrentMediaTime() - started)
    }

    /// A placeholder shaped like a window: a title bar, a sidebar and a few lines of content. Shown until the real picture arrives.
    private func drawSkeleton(in frame: CGRect, opacity: CGFloat) {
        guard opacity > 0.01 else { return }
        let ink = NSColor.labelColor
        func block(_ rect: CGRect, _ alpha: CGFloat, radius: CGFloat = 3) {
            ink.withAlphaComponent(alpha * opacity).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        let barHeight = min(max(frame.height * 0.11, 12), 22)
        block(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: barHeight), 0.10, radius: 0)
        // A short pill where the window title would be. (No traffic-light dots: the hint chip
        // sits on that corner.)
        let pillHeight = min(barHeight * 0.36, 7)
        let pillWidth = min(frame.width * 0.28, 110)
        block(CGRect(x: frame.midX - pillWidth / 2, y: frame.minY + (barHeight - pillHeight) / 2,
                     width: pillWidth, height: pillHeight), 0.16, radius: pillHeight / 2)
        let body = CGRect(x: frame.minX, y: frame.minY + barHeight, width: frame.width, height: frame.height - barHeight)
            .insetBy(dx: 10, dy: 10)
        guard body.width > 40, body.height > 24 else { return }
        let sidebarWidth = min(body.width * 0.24, 70)
        block(CGRect(x: body.minX, y: body.minY, width: sidebarWidth, height: body.height), 0.08, radius: 4)
        let lineHeight = min(max(body.height * 0.07, 5), 9)
        let lineX = body.minX + sidebarWidth + 10
        let lineSpace = body.maxX - lineX
        let widths: [CGFloat] = [0.55, 0.95, 0.85, 0.9, 0.6, 0.8, 0.4]
        var y = body.minY + 2
        for (index, share) in widths.enumerated() where y + lineHeight <= body.maxY {
            block(CGRect(x: lineX, y: y, width: lineSpace * share, height: lineHeight), index == 0 ? 0.16 : 0.09)
            y += lineHeight * (index == 0 ? 2.4 : 1.9)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !tiles.isEmpty else {
            drawCentred("No other windows", font: emptyFont, color: .secondaryLabelColor, in: bounds)
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let palette = isDark ? HintPalette.dark : HintPalette.light

        for (tile, frame) in zip(tiles, layout.previewFrames) {
            let matches = typed.isEmpty || tile.label.hasPrefix(typed)
            draw(tile, in: frame, palette: palette, opacity: matches ? 1 : unmatchedOpacity)
        }

        if layout.hiddenCount > 0 {
            let note = NSAttributedString(string: "+\(layout.hiddenCount) more", attributes: [
                .font: noteFont, .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let size = note.size()
            note.draw(at: CGPoint(
                x: bounds.width - SwitcherGridLayout.padding - size.width,
                y: bounds.height - (SwitcherGridLayout.padding + size.height) / 2
            ))
        }
    }

    private func draw(_ tile: SwitcherTile, in frame: CGRect, palette: HintPalette, opacity: CGFloat) {
        let covered = tile.part == .covered

        // Title line: icon, title, then markers at the right end.
        let lineHeight = SwitcherGridLayout.titleLineHeight
        let line = CGRect(x: frame.minX, y: frame.minY - lineHeight, width: frame.width, height: lineHeight)
        let iconRect = CGRect(x: line.minX + 1, y: line.midY - iconSize / 2 - 1, width: iconSize, height: iconSize)
        tile.appIcon?.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: opacity, respectFlipped: true, hints: nil)

        var markers = ""
        if tile.audio { markers += "♪" }
        if tile.activity { markers += markers.isEmpty ? "●" : " ●" }
        var titleRight = line.maxX
        if !markers.isEmpty {
            let marker = NSAttributedString(string: markers, attributes: [
                .font: markerFont, .foregroundColor: NSColor.systemGreen.withAlphaComponent(opacity),
            ])
            let size = marker.size()
            marker.draw(at: CGPoint(x: line.maxX - size.width - 1, y: line.midY - size.height / 2 - 1))
            titleRight = line.maxX - size.width - 6
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let titleColor: NSColor = covered ? .secondaryLabelColor : .labelColor
        let title = NSAttributedString(string: tile.title, attributes: [
            .font: titleFont, .foregroundColor: titleColor.withAlphaComponent(opacity), .paragraphStyle: paragraph,
        ])
        let titleX = iconRect.maxX + 6
        let titleHeight = title.size().height
        title.draw(in: CGRect(
            x: titleX, y: line.midY - titleHeight / 2 - 1, width: max(titleRight - titleX, 0), height: titleHeight
        ))

        // The picture, or a skeleton window until one arrives; the two cross-fade.
        let clip = NSBezierPath(roundedRect: frame, xRadius: previewRadius, yRadius: previewRadius)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor(white: 0.5, alpha: 0.18).setFill()
        frame.fill()
        let pictureOpacity = (covered ? coveredOpacity : 1) * opacity
        let reveal = tile.preview == nil ? 0 : revealProgress(for: tile.id)
        drawSkeleton(in: frame, opacity: (1 - reveal) * pictureOpacity)
        if let preview = tile.preview {
            let image = NSImage(cgImage: preview, size: .zero)
            image.draw(
                in: aspectFit(CGSize(width: preview.width, height: preview.height), in: frame),
                from: .zero, operation: .sourceOver, fraction: pictureOpacity * reveal, respectFlipped: true, hints: nil
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        // A hairline just strong enough to separate a preview from the glass around it.
        NSColor.labelColor.withAlphaComponent(0.06 * opacity).setStroke()
        let border = NSBezierPath(
            roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: previewRadius, yRadius: previewRadius
        )
        border.lineWidth = 1
        border.stroke()

        drawLabel(tile.label, at: CGPoint(x: frame.minX + 6, y: frame.minY + 6), palette: palette, opacity: opacity)
    }

    /// The hint chip, in the same style as hint mode's labels.
    private func drawLabel(_ label: String, at origin: CGPoint, palette: HintPalette, opacity: CGFloat) {
        let matchedCount = (typed.isEmpty || !label.hasPrefix(typed)) ? 0 : min(typed.count, label.count)
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: String(label.prefix(matchedCount)), attributes: [
            .font: labelFont, .foregroundColor: palette.matchedText.withAlphaComponent(opacity),
        ]))
        text.append(NSAttributedString(string: String(label.dropFirst(matchedCount)), attributes: [
            .font: labelFont, .foregroundColor: palette.text.withAlphaComponent(opacity),
        ]))
        let size = text.size()
        let chip = CGRect(x: origin.x, y: origin.y, width: (size.width + 12).rounded(), height: (size.height + 6).rounded())
        let path = NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5)
        NSGraphicsContext.saveGraphicsState()
        palette.shadow.set()
        palette.fill.withAlphaComponent(opacity).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        palette.edge.withAlphaComponent(opacity).setStroke()
        let edge = NSBezierPath(roundedRect: chip.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
        edge.lineWidth = 1
        edge.stroke()
        text.draw(at: CGPoint(x: chip.minX + 6, y: chip.minY + 3))
    }

    private func aspectFit(_ size: CGSize, in frame: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return frame }
        let scale = min(frame.width / size.width, frame.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: frame.midX - fitted.width / 2, y: frame.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }

    private func drawCentred(_ string: String, font: NSFont, color: NSColor, in rect: CGRect) {
        let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}

/// Shown in place of the grid when Screen Recording has not been granted.
final class SwitcherNoticeView: NSView {
    static let size = CGSize(width: 420, height: 150)

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = 22
        let width = bounds.width - inset * 2
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let title = NSAttributedString(string: "Window switcher needs Screen Recording", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        title.draw(at: CGPoint(x: inset, y: 20))

        let body = NSAttributedString(
            string: "Sigil shows a preview of each window. Allow it in System Settings → Privacy & Security → "
                + "Screen Recording, then quit and reopen Sigil.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ]
        )
        body.draw(in: CGRect(x: inset, y: 48, width: width, height: 60))

        let footer = NSAttributedString(string: "Esc to close", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        footer.draw(at: CGPoint(x: inset, y: bounds.height - 28))
    }
}

/// A stretchable rounded-rectangle mask for an `NSVisualEffectView`. Rounding the view with a
/// layer corner radius clips only the glass: the window's shadow and edge line are still drawn
/// for the full square frame, which shows as a second, sharp corner. A mask image shapes the
/// window itself, so the shadow follows the same curve.
enum GlassMask {
    static func roundedRect(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
