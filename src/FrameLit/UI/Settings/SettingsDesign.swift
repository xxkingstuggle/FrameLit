import AppKit

/// Native system-semantic colors and Liquid Glass surface helpers.
enum SettingsDesign {
    static var window: NSColor { .windowBackgroundColor }
    static var card: NSColor { .controlBackgroundColor }

    static var well: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor.white.withAlphaComponent(0.04)
                : NSColor.black.withAlphaComponent(0.035)
        }
    }

    static var hairline: NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            if isDark {
                return NSColor.white.withAlphaComponent(highContrast ? 0.34 : 0.10)
            }
            return NSColor.black.withAlphaComponent(highContrast ? 0.28 : 0.09)
        }
    }

    static var selectedRow: NSColor {
        let alpha: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.26 : 0.15
        return NSColor.controlAccentColor.withAlphaComponent(alpha)
    }

    static func gridCanvasBackground(isDark: Bool, reduceTransparency: Bool) -> NSColor {
        if isDark {
            return NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16,
                           alpha: reduceTransparency ? 0.96 : 0.58)
        }
        return NSColor(srgbRed: 0.93, green: 0.945, blue: 0.965,
                       alpha: reduceTransparency ? 0.98 : 0.72)
    }

    static func desktopWallpaperGradient(isDark: Bool) -> NSGradient? {
        if isDark {
            return NSGradient(colorsAndLocations:
                (NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 0.66), 0.0),
                (NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.62), 0.52),
                (NSColor(srgbRed: 0.13, green: 0.145, blue: 0.165, alpha: 0.66), 1.0))
        }
        return NSGradient(colorsAndLocations:
            (NSColor(srgbRed: 0.93, green: 0.945, blue: 0.97, alpha: 0.78), 0.0),
            (NSColor(srgbRed: 0.955, green: 0.965, blue: 0.985, alpha: 0.74), 0.55),
            (NSColor(srgbRed: 0.92, green: 0.94, blue: 0.965, alpha: 0.78), 1.0))
    }
}

/// Structural 1px hairline divider that responds to Light/Dark and Increase Contrast.
final class SettingsHairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        layer?.backgroundColor = SettingsDesign.hairline.cgColor
    }
}

/// A single system material under the window contents. Keeping it separate
/// lets the window hide the glass without reparenting controls on focus changes.
final class SettingsWindowSurface: NSView {
    let glassBackdrop: NSView

    var showsGlass: Bool {
        get { !glassBackdrop.isHidden }
        set { glassBackdrop.isHidden = !newValue }
    }

    init(content: NSView) {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 0
        glass.contentView = NSView()
        glassBackdrop = glass
        super.init(frame: content.frame)
        showsGlass = false
        for view in [glassBackdrop, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    required init?(coder: NSCoder) { nil }
}

/// The grid itself is precisely the usable work area. Menu bar, dock and rulers
/// live outside it, so decoration never changes the existing coordinate mapping.
final class DesktopGridWell: NSView {
    let grid: AreaGridView
    init(grid: AreaGridView, flexible: Bool = false) {
        self.grid = grid
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 34),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -50),
        ])
        if !flexible { grid.heightAnchor.constraint(equalTo: grid.widthAnchor, multiplier: 0.45).isActive = true }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let wellRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let wellPath = NSBezierPath(roundedRect: wellRect, xRadius: 12, yRadius: 12)
        SettingsDesign.well.setFill()
        wellPath.fill()
        (isDark ? NSColor.white : NSColor.black)
            .withAlphaComponent(highContrast ? 0.32 : (isDark ? 0.08 : 0.06))
            .setStroke()
        wellPath.lineWidth = highContrast ? 1.0 : 0.5
        wellPath.stroke()

        let work = grid.frame
        let desktop = NSRect(x: work.minX - 2, y: work.minY - 16, width: work.width + 4, height: work.height + 44)
        let desktopPath = NSBezierPath(roundedRect: desktop, xRadius: 10, yRadius: 10)

        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2),
                          blur: 8,
                          color: NSColor.black.withAlphaComponent(isDark ? 0.26 : 0.08).cgColor)
            SettingsDesign.gridCanvasBackground(isDark: isDark, reduceTransparency: false).setFill()
            desktopPath.fill()
            ctx.restoreGState()
        }

        NSGraphicsContext.saveGraphicsState()
        desktopPath.addClip()
        SettingsDesign.desktopWallpaperGradient(isDark: isDark)?.draw(in: desktop, angle: -24)

        // Miniature frosted top menu bar
        let menuBarRect = NSRect(x: desktop.minX, y: desktop.minY, width: desktop.width, height: 15)
        (isDark ? NSColor.white.withAlphaComponent(0.06) : NSColor.white.withAlphaComponent(0.62)).setFill()
        menuBarRect.fill()
        (isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.06)).setFill()
        NSRect(x: desktop.minX, y: menuBarRect.maxY - 0.5, width: desktop.width, height: 0.5).fill()

        (isDark ? NSColor.white.withAlphaComponent(0.45) : NSColor.black.withAlphaComponent(0.30)).setFill()
        NSBezierPath(ovalIn: NSRect(x: desktop.minX + 9, y: desktop.minY + 5, width: 5, height: 5)).fill()
        (isDark ? NSColor.white.withAlphaComponent(0.26) : NSColor.black.withAlphaComponent(0.18)).setFill()
        NSBezierPath(roundedRect: NSRect(x: desktop.minX + 19, y: desktop.minY + 6, width: 32, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        NSBezierPath(roundedRect: NSRect(x: desktop.minX + 56, y: desktop.minY + 6, width: 20, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        for i in 0..<4 {
            NSBezierPath(roundedRect: NSRect(x: desktop.maxX - 14 - CGFloat(i) * 11, y: desktop.minY + 6, width: 6.5, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
        }

        // Miniature frosted glass Dock pill
        let dock = NSRect(x: work.midX - 60, y: work.maxY + 5, width: 120, height: 19)
        let dockPath = NSBezierPath(roundedRect: dock, xRadius: 6.5, yRadius: 6.5)
        (isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.white.withAlphaComponent(0.68)).setFill()
        dockPath.fill()
        (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.08)).setStroke()
        dockPath.lineWidth = 0.5
        dockPath.stroke()
        let dockColors: [NSColor] = [
            NSColor.controlAccentColor.withAlphaComponent(0.88),
            NSColor.systemTeal.withAlphaComponent(0.62),
            NSColor.systemIndigo.withAlphaComponent(0.62),
            NSColor.systemOrange.withAlphaComponent(0.62),
            NSColor.systemPink.withAlphaComponent(0.58),
            NSColor.secondaryLabelColor.withAlphaComponent(0.32),
        ]
        for (i, swatch) in dockColors.enumerated() {
            swatch.setFill()
            NSBezierPath(roundedRect: NSRect(x: dock.minX + 7 + CGFloat(i) * 18.5, y: dock.minY + 3.5, width: 13.5, height: 12), xRadius: 3.5, yRadius: 3.5).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Crisp outer display bezel stroke
        (isDark ? NSColor.white.withAlphaComponent(highContrast ? 0.45 : 0.16)
                : NSColor.black.withAlphaComponent(highContrast ? 0.35 : 0.12)).setStroke()
        desktopPath.lineWidth = highContrast ? 1.25 : 0.75
        desktopPath.stroke()

        // Ruler ticks & coordinates
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium),
            .foregroundColor: highContrast ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor,
        ]
        for i in 0...4 {
            let text = "\(i * 25)" as NSString
            let width = text.size(withAttributes: attrs).width
            let tickX = work.minX + work.width * CGFloat(i) / 4
            text.draw(at: NSPoint(x: tickX - width / 2, y: 4), withAttributes: attrs)
            NSColor.separatorColor.withAlphaComponent(highContrast ? 0.85 : 0.45).setStroke()
            let tick = NSBezierPath()
            tick.lineWidth = 0.75
            tick.move(to: NSPoint(x: tickX, y: 14))
            tick.line(to: NSPoint(x: tickX, y: 17))
            tick.stroke()
        }
        for i in 0...2 {
            ("\(i * 50)" as NSString).draw(at: NSPoint(x: 3, y: work.minY + work.height * CGFloat(i) / 2 - 5), withAttributes: attrs)
        }
        // Width dimension lives below the desktop; the live HUD stays in the selection.
        for frame in grid.displayFrames.prefix(1) {
            let r = GridEditorGeometry(size: grid.bounds.size, preset: grid.preset).rect(for: frame)
            let y = work.maxY + 39
            NSColor.controlAccentColor.withAlphaComponent(0.65).setStroke()
            let line = NSBezierPath()
            line.lineWidth = 0.75
            line.move(to: NSPoint(x: work.minX + r.minX, y: y))
            line.line(to: NSPoint(x: work.minX + r.maxX, y: y))
            for x in [work.minX + r.minX, work.minX + r.maxX] {
                line.move(to: NSPoint(x: x, y: y - 3))
                line.line(to: NSPoint(x: x, y: y + 3))
            }
            line.stroke()
            let text = String(format: "%.0f%%", r.width / max(1, work.width) * 100) as NSString
            let dimAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold),
                .foregroundColor: NSColor.controlAccentColor.withAlphaComponent(0.85),
            ]
            let size = text.size(withAttributes: dimAttrs)
            text.draw(at: NSPoint(x: work.minX + r.midX - size.width / 2, y: y - 11.5), withAttributes: dimAttrs)
        }
    }
}

/// Keeps native segmented-control input, keyboard navigation and accessibility,
/// while matching the capsule surface in the design.
final class ResolutionSegmentedControl: NSSegmentedControl {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let capsule = bounds.insetBy(dx: 0.5, dy: 0.5)
        let trackPath = NSBezierPath(roundedRect: capsule, xRadius: 8, yRadius: 8)
        SettingsDesign.well.setFill()
        trackPath.fill()
        (isDark ? NSColor.white : NSColor.black)
            .withAlphaComponent(highContrast ? 0.45 : (isDark ? 0.08 : 0.06))
            .setStroke()
        trackPath.lineWidth = highContrast ? 0.9 : 0.5
        trackPath.stroke()

        guard segmentCount > 0 else { return }
        let width = capsule.width / CGFloat(segmentCount)
        for index in 0..<segmentCount {
            let rect = NSRect(x: capsule.minX + CGFloat(index) * width, y: capsule.minY,
                              width: width, height: capsule.height)
            if index == selectedSegment {
                let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
                (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.white).setFill()
                pill.fill()
                (isDark ? NSColor.white : NSColor.black)
                    .withAlphaComponent(highContrast ? 0.45 : (isDark ? 0.14 : 0.08))
                    .setStroke()
                pill.lineWidth = 0.5
                pill.stroke()
            }
            let text = (label(forSegment: index) ?? "") as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: index == selectedSegment ? .semibold : .medium),
                .foregroundColor: index == selectedSegment ? NSColor.labelColor : NSColor.secondaryLabelColor
            ]
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
        }
    }
}
