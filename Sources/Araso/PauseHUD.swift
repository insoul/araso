import Cocoa
import ArasoCore

/// What Araso is doing, for a moment under the caret: a white A when it pauses (struck through, on
/// gray) or resumes in a text field (on the accent color), a fixed mode's glyph when the mode switches
/// (orange for Korean). The menu bar icon can't show it (the bundle is signed, so the icon is fixed).
/// It looks like the system's own input source indicator (macOS 26 and later), centered under the
/// caret; the joined mark doesn't read at this size.
@MainActor enum PauseHUD {
    private static var panel: NSPanel?
    private static var imageView: NSImageView?
    /// Bumped on every show, so an older fade-out leaves a newer icon alone.
    private static var shown = 0

    /// The system indicator's capsule.
    static let size = NSSize(width: 30, height: CaretPanel.indicatorHeight)

    /// The bundle's icons: the modes' glyphs (drawn by make-icon.swift). nil outside an app bundle
    /// (development).
    static func icon(_ name: String) -> NSImage? {
        let image = Bundle.main.url(forResource: name, withExtension: "tiff").flatMap(NSImage.init(contentsOf:))
        image?.isTemplate = true
        return image
    }

    private static let icons = (on: letter(slashed: false), paused: letter(slashed: true))

    /// The A, black to be tinted; the stroke through it has a clear gap cut around it, so it stands
    /// apart from the letter.
    private static func letter(slashed: Bool) -> NSImage {
        let side = NSSize(width: 16, height: 16)
        let image = NSImage(size: side, flipped: false) { rect in
            let base = NSFont.systemFont(ofSize: 14, weight: .heavy)
            let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 14) } ?? base
            let text = NSAttributedString(string: "A", attributes: [.font: font, .foregroundColor: NSColor.black])
            let size = text.size()
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            if slashed, let context = NSGraphicsContext.current?.cgContext {
                let from = CGPoint(x: 2, y: rect.height - 2), to = CGPoint(x: rect.width - 2, y: 2)
                context.setLineCap(.round)
                context.setBlendMode(.clear)
                context.setLineWidth(3.2)
                context.move(to: from); context.addLine(to: to); context.strokePath()
                context.setBlendMode(.normal)
                context.setStrokeColor(NSColor.black.cgColor)
                context.setLineWidth(1.4)
                context.move(to: from); context.addLine(to: to); context.strokePath()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The icon that stands for `mode`: A/한 for the automatic mode (struck through while the
    /// text field is paused), 한 and A for the fixed ones.
    /// Paused, any mode shows the automatic mode's icon struck through: nothing is decided there.
    /// In the automatic mode the language it types (`InputSession.pausedLanguage`) stays solid and
    /// the other is faint.
    static func icon(for mode: Mode, paused: Bool = false, language: FixedLanguage? = nil) -> NSImage? {
        if paused {
            guard mode == .auto, let language else { return icon("ArasoAutoPaused") }
            return icon(language == .korean ? "ArasoAutoPausedKorean" : "ArasoAutoPausedEnglish") ?? icon("ArasoAutoPaused")
        }
        switch mode {
        case .auto: return icon("ArasoAuto")
        case .korean: return icon("ArasoKorean")
        case .english: return icon("ArasoEnglish")
        }
    }

    static func label(for mode: Mode) -> String {
        switch mode {
        case .auto: return L("Araso: automatic")
        case .korean: return L("Araso: Korean")
        case .english: return L("Araso: English")
        }
    }

    /// The mode just switched to, for a moment under the caret. `seconds`: longer on entering a
    /// text field, where the eye isn't on the caret yet.
    static func show(mode: Mode, caret: NSRect, seconds: TimeInterval = 1.2) {
        guard let image = icon(for: mode) else { return }
        show(image, label: label(for: mode), fill: CaretPanel.fill(for: mode), caret: caret, seconds: seconds)
    }

    /// `caret` is the caret's line in screen coordinates, or `.zero` when the app doesn't say.
    /// Paused in the automatic mode, the menu bar item's icon: A/한 struck through, the language
    /// typed (`InputSession.pausedLanguage`) solid, on that fixed mode's color.
    static func show(paused: Bool, language: FixedLanguage = .english, mode: Mode, caret: NSRect) {
        let korean = paused && language == .korean
        let image = paused ? (mode == .auto ? icon(for: mode, paused: true, language: language) : nil) ?? icons.paused : icons.on
        show(image, label: paused ? (korean ? L("Araso paused: Korean") : L("Araso paused")) : L("Araso resumed"),
             fill: paused ? (mode == .auto ? CaretPanel.fill(for: Mode(language)) : Paper.reset) : nil, caret: caret)
    }

    private static func show(_ image: NSImage, label: String, fill: NSColor? = nil, caret: NSRect, seconds: TimeInterval = 1.2) {
        let (panel, imageView) = make()
        imageView.image = image
        imageView.setAccessibilityLabel(label)
        // `Paper`'s colors are dynamic: they resolve under the panel's appearance.
        let color = fill ?? CaretPanel.indicatorFill
        var resolved = color.cgColor
        panel.contentView?.effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        panel.contentView?.layer?.backgroundColor = resolved
        panel.setFrame(NSRect(origin: CaretPanel.origin(for: size, caret: caret, gap: CaretPanel.indicatorGap, centered: true), size: size),
                       display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        shown += 1
        let current = shown
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard current == shown else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if current == shown { panel.orderOut(nil) } }
            }
        }
    }

    private static func make() -> (NSPanel, NSImageView) {
        if let panel, let imageView { return (panel, imageView) }
        let panel = CaretPanel.make(size: size)

        let capsule = NSView()
        capsule.wantsLayer = true
        capsule.layer?.cornerRadius = size.height / 2
        capsule.layer?.cornerCurve = .continuous

        let imageView = NSImageView()
        imageView.contentTintColor = .white
        imageView.imageScaling = .scaleNone
        imageView.translatesAutoresizingMaskIntoConstraints = false
        capsule.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: capsule.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
        ])
        panel.contentView = capsule
        self.panel = panel
        self.imageView = imageView
        return (panel, imageView)
    }
}
