// Draws the menu-bar input source icon: A, 아 and あ (all read "a") drawn at one spot and cut
// into rows, one per language: the top of A, the middle of 아, the bottom of あ. One icon
// whatever is switched on: the bundle is signed, so it can't change at runtime.
// Black on transparent, so macOS can tint it (TISIconIsTemplate), at 1x and 2x in one TIFF.
// --glyph <text> draws that text alone instead (한 and A: the fixed modes' indicators).
// --split draws A left of a slash and 한 right of it, each cut along it, the slash a clear gap:
// the automatic mode. --slash strikes it through: the menu bar item's automatic mode while paused.
// --dim <A|한> draws that one faint: with --slash, the language a paused
// text field doesn't type (the menu bar item, `InputSession.pausedLanguage`). --layer draws part
// of that, for the item to color the language typed: active is its letter and the slash, rest
// the faint letter.
// usage: swift scripts/make-icon.swift [--slash] [--glyph <text> | --split [--dim <A|한> [--layer active|rest]]] <out.tiff>
import AppKit
import CoreText

let out = URL(fileURLWithPath: CommandLine.arguments.last!)
let slashed = CommandLine.arguments.contains("--slash")
let glyph = CommandLine.arguments.firstIndex(of: "--glyph").flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
let split = CommandLine.arguments.contains("--split")
let dimmed = CommandLine.arguments.firstIndex(of: "--dim").flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
/// How much of --dim's letter shows: a template image is tinted through its alpha.
let dimAlpha: CGFloat = 0.3
let layer = CommandLine.arguments.firstIndex(of: "--layer").flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
let W: CGFloat = 20, H: CGFloat = 16

func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight) -> CTFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
    return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
}

/// Outline of `text` centred on (cx, cy), y measured from the top. Each run uses its own
/// (fallback) font, so 가 and あ get real Hangul and kana outlines.
func glyphPath(_ text: String, size: CGFloat, cx: CGFloat, cy: CGFloat) -> CGPath {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: roundedFont(size, .heavy)]))
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
        for i in 0..<count {
            if let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) {
                path.addPath(g, transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
            }
        }
    }
    let box = path.boundingBoxOfPath
    var move = CGAffineTransform(translationX: cx - box.midX, y: (H - cy) - box.midY)
    return path.copy(using: &move)!
}

/// One row per language, top to bottom, at one spot: each row shows only its own letter, so the
/// top of A runs into the middle of 아 and the bottom of あ.
struct Mark {
    /// (letter, font size), top row first.
    let letters: [(String, CGFloat)]
}

let mark = glyph.map { Mark(letters: [($0, 15)]) } ?? Mark(letters: [("A", 18), ("아", 17), ("あ", 17)])
/// Clear space between rows.
let gap: CGFloat = 1
/// Clear space along --split's slash.
let splitGap: CGFloat = 1.4

func representation(_ mark: Mark, scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let c = context.cgContext
    c.setFillColor(NSColor.black.cgColor)

    if split {
        // Bottom left to top right through the centre (y up here), and where it meets the edges.
        // Steeper than A's left leg, so the cut leaves A's crossbar; each letter sits off the
        // slash by `shift`, close enough that the gap cuts through both.
        // The slash sits 1 left of centre: 한 is wider than A, and would touch the right edge.
        let lean: CGFloat = 2.5, shift: CGFloat = 2.5, mid = W / 2 - 1
        let from = CGPoint(x: mid - lean, y: 1), to = CGPoint(x: mid + lean, y: H - 1)
        let slope = (to.x - from.x) / (to.y - from.y)
        let bottomX = from.x - from.y * slope, topX = from.x + (H - from.y) * slope
        let left = [CGPoint(x: 0, y: 0), CGPoint(x: bottomX, y: 0), CGPoint(x: topX, y: H), CGPoint(x: 0, y: H)]
        let right = [CGPoint(x: bottomX, y: 0), CGPoint(x: W, y: 0), CGPoint(x: W, y: H), CGPoint(x: topX, y: H)]
        for (text, side, cx) in [("A", left, mid - shift), ("한", right, mid + shift)] {
            if layer == (text == dimmed ? "active" : "rest") { continue }
            c.saveGState()
            c.addLines(between: side); c.closePath(); c.clip()
            c.setFillColor(NSColor.black.withAlphaComponent(text == dimmed ? dimAlpha : 1).cgColor)
            c.addPath(glyphPath(text, size: 15, cx: cx, cy: H / 2)); c.fillPath()
            c.restoreGState()
        }
        // The slash is only a clear cut, as the rows of the Araso mark are.
        c.setBlendMode(.clear)
        c.setLineWidth(splitGap)
        c.move(to: CGPoint(x: bottomX, y: 0)); c.addLine(to: CGPoint(x: topX, y: H)); c.strokePath()
        c.setBlendMode(.normal)
    } else {
        let rows = CGFloat(mark.letters.count)
        for (i, (text, size)) in mark.letters.enumerated() {
            // Row edges measured from the top; the gap is split between neighbouring rows.
            let top = H * CGFloat(i) / rows + (i == 0 ? 0 : gap / 2)
            let bottom = H * CGFloat(i + 1) / rows - (i == mark.letters.count - 1 ? 0 : gap / 2)
            c.saveGState()
            c.clip(to: CGRect(x: 0, y: H - bottom, width: W, height: bottom - top))
            c.addPath(glyphPath(text, size: size, cx: W / 2, cy: H / 2)); c.fillPath()
            c.restoreGState()
        }
    }
    if slashed {
        // Top left to bottom right, with a clear gap cut around it so it stands apart from the letters.
        let from = CGPoint(x: 2, y: H - 1), to = CGPoint(x: W - 2, y: 1)
        c.setLineCap(.round)
        c.setBlendMode(.clear)
        c.setLineWidth(3.2)
        c.move(to: from); c.addLine(to: to); c.strokePath()
        c.setBlendMode(.normal)
        if layer != "rest" {
            c.setStrokeColor(NSColor.black.cgColor)
            c.setLineWidth(1.4)
            c.move(to: from); c.addLine(to: to); c.strokePath()
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let image = NSImage(size: NSSize(width: W, height: H))
image.addRepresentation(representation(mark, scale: 1))
image.addRepresentation(representation(mark, scale: 2))
try! image.tiffRepresentation!.write(to: out)
