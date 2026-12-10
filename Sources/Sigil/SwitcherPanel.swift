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

    /// How dark the working display is tinted behind the panel.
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
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.masksToBounds = true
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

    func update(tiles: [SwitcherTile], layout: SwitcherGridLayout.Result, typed: String) {
        self.tiles = tiles
        self.layout = layout
        self.typed = typed
        needsDisplay = true
    }

    func setTyped(_ typed: String) {
        self.typed = typed
        needsDisplay = true
    }

    func setPreview(_ image: CGImage, for id: CGWindowID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].preview = image
        needsDisplay = true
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

        // Preview, or the app icon while no picture is available.
        let clip = NSBezierPath(roundedRect: frame, xRadius: previewRadius, yRadius: previewRadius)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor(white: 0.5, alpha: 0.18).setFill()
        frame.fill()
        let pictureOpacity = (covered ? coveredOpacity : 1) * opacity
        if let preview = tile.preview {
            let image = NSImage(cgImage: preview, size: .zero)
            image.draw(
                in: aspectFit(CGSize(width: preview.width, height: preview.height), in: frame),
                from: .zero, operation: .sourceOver, fraction: pictureOpacity, respectFlipped: true, hints: nil
            )
        } else if let icon = tile.appIcon {
            let side = min(64, frame.width * 0.6, frame.height * 0.6)
            icon.draw(
                in: CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side),
                from: .zero, operation: .sourceOver, fraction: pictureOpacity, respectFlipped: true, hints: nil
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.separatorColor.setStroke()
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
                + "Screen Recording, then press Control + Shift + Space again.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ]
        )
        body.draw(in: CGRect(x: inset, y: 48, width: width, height: 60))

        let footer = NSAttributedString(string: "Esc to close", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        footer.draw(at: CGPoint(x: inset, y: bounds.height - 28))
    }
}
