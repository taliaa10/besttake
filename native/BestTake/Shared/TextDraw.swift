import SwiftUI
import CoreText
import CoreGraphics

/// Draws a text item exactly like the artifact's canvas (app.js drawItem): TikTok Sans Medium,
/// tracking −1%, centered, wrapped at 84% of the width, line height 1.16, and the 5 styles
/// (plain · outline · box · soft · shadow) with per-line TikTok boxes.
/// The same code draws the preview and the exported video, so they always match.
enum TextDraw {
    struct Item {
        var text: String
        var x: Double, y: Double          // center, 0…1
        var px: Double                    // size in px on a 1080-wide frame
        var color: String
        var bg: String?
        var style: String
        var upper = false
        var rotation: Double = 0
        var align = "center"
    }

    static func item(_ t: BTTextOverlay) -> Item {
        Item(text: t.text, x: t.x, y: t.y, px: t.px, color: t.textColor, bg: t.boxColor.count > 7 ? nil : t.boxColor, style: t.style, rotation: t.rotation, align: t.align)
    }

    static func caption(_ text: String, _ c: BTCaptions) -> Item {
        Item(text: text, x: 0.5, y: c.y, px: c.size, color: c.color, bg: nil, style: "outline", upper: c.upper)
    }

    private static func cg(_ hex: String, _ a: CGFloat = 1) -> CGColor { CGColor.fromHex(hex).copy(alpha: a) ?? CGColor.fromHex(hex) }

    private static func line(_ s: String, _ font: CTFont, _ fs: CGFloat, _ color: CGColor) -> CTLine {
        let a = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): -0.01 * fs,
        ])
        return CTLineCreateWithAttributedString(a)
    }

    private static func width(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }

    static func wrap(_ text: String, _ font: CTFont, _ fs: CGFloat, maxW: CGFloat) -> [String] {
        var out: [String] = []
        for para in text.components(separatedBy: "\n") {
            var cur = ""
            for word in para.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) {
                let test = cur.isEmpty ? word : cur + " " + word
                if !cur.isEmpty && width(line(test, font, fs, CGColor(gray: 1, alpha: 1))) > maxW { out.append(cur); cur = word } else { cur = test }
            }
            out.append(cur)
        }
        return out
    }

    /// Draws into a context whose origin is top-left, y down (flip before calling for CG's default).
    static func draw(_ c: CGContext, _ it: Item, W: CGFloat, H: CGFloat) {
        let S = W / 1080
        let fs = CGFloat(it.px) * S
        guard fs > 0 else { return }
        let font = BTFonts.ctFont(fs)
        let text = it.upper ? it.text.uppercased() : it.text
        let lines = wrap(text, font, fs, maxW: W * 0.84)
        let lh = fs * 1.16
        let fg = cg(it.color)
        let ctl = lines.map { line($0, font, fs, fg) }
        let maxW = max(1, ctl.map(width).max() ?? 1)
        let boxed = it.style == "box" || it.style == "soft"
        let padX = boxed ? fs * 0.36 : fs * 0.1, padY = boxed ? fs * 0.12 : fs * 0.05
        let bw = maxW + padX * 2, bh = CGFloat(lines.count) * lh + padY * 2
        let cx = W * CGFloat(it.x), cy = H * CGFloat(it.y)
        let y0 = cy - bh / 2
        // each line's center: all centered, or lined up on the left / right edge of the block
        func lineX(_ lw: CGFloat) -> CGFloat {
            it.align == "left" ? cx - bw / 2 + padX + lw / 2 : it.align == "right" ? cx + bw / 2 - padX - lw / 2 : cx
        }
        c.saveGState()
        if it.rotation != 0 { c.translateBy(x: cx, y: cy); c.rotate(by: CGFloat(it.rotation * .pi / 180)); c.translateBy(x: -cx, y: -cy) }
        if boxed {
            let r = fs * 0.26
            let rows: [(L: CGFloat, R: CGFloat, T: CGFloat, B: CGFloat)] = ctl.enumerated().map { i, l in
                let w = width(l) + padX * 2, lc = lineX(width(l))
                return (lc - w / 2, lc + w / 2, i == 0 ? y0 : y0 + padY + lh * CGFloat(i), i == ctl.count - 1 ? y0 + bh : y0 + padY + lh * CGFloat(i + 1))
            }
            let p = CGMutablePath()
            for o in rows { p.addRoundedRect(in: CGRect(x: o.L, y: o.T, width: o.R - o.L, height: o.B - o.T), cornerWidth: min(r, (o.R - o.L) / 2), cornerHeight: min(r, (o.B - o.T) / 2)) }
            for i in 0..<max(0, rows.count - 1) {
                let A = rows[i], Bw = rows[i + 1], J = A.B
                let L = max(A.L, Bw.L), R = min(A.R, Bw.R)
                p.addRect(CGRect(x: L, y: J - r, width: R - L, height: r * 2))
                let dl = A.L - Bw.L, dr = Bw.R - A.R
                let fl = min(r, abs(dl)), fr = min(r, abs(dr))
                // inner curves where the line widths step (y-down coordinates, same as the canvas)
                if dl > 0.5 { p.move(to: CGPoint(x: A.L, y: J)); p.addLine(to: CGPoint(x: A.L, y: J - fl)); p.addArc(center: CGPoint(x: A.L - fl, y: J - fl), radius: fl, startAngle: 0, endAngle: .pi / 2, clockwise: false); p.closeSubpath() }
                else if dl < -0.5 { p.move(to: CGPoint(x: Bw.L, y: J)); p.addLine(to: CGPoint(x: Bw.L - fl, y: J)); p.addArc(center: CGPoint(x: Bw.L - fl, y: J + fl), radius: fl, startAngle: -.pi / 2, endAngle: 0, clockwise: false); p.closeSubpath() }
                if dr > 0.5 { p.move(to: CGPoint(x: A.R, y: J)); p.addLine(to: CGPoint(x: A.R, y: J - fr)); p.addArc(center: CGPoint(x: A.R + fr, y: J - fr), radius: fr, startAngle: .pi, endAngle: .pi / 2, clockwise: true); p.closeSubpath() }
                else if dr < -0.5 { p.move(to: CGPoint(x: Bw.R, y: J)); p.addLine(to: CGPoint(x: Bw.R + fr, y: J)); p.addArc(center: CGPoint(x: Bw.R + fr, y: J + fr), radius: fr, startAngle: -.pi / 2, endAngle: .pi, clockwise: true); p.closeSubpath() }
            }
            c.addPath(p)
            c.setFillColor(cg(it.bg ?? "#FFFFFF", it.style == "soft" ? 0.5 : 1))
            c.fillPath(using: .winding)
        }
        if it.style == "shadow" {
            // CG shadows are in device pixels (y up); the canvas's are in its own px (y down)
            let sc = max(0.0001, hypot(c.ctm.c, c.ctm.d))
            c.setShadow(offset: CGSize(width: 0, height: -fs * 0.04 * sc), blur: fs * 0.18 * sc, color: CGColor(gray: 0, alpha: 0.65))
        }
        let lw = it.style == "outline" ? fs * 0.16 : 0
        for (i, l) in ctl.enumerated() {
            let w = width(l)
            var asc: CGFloat = 0, desc: CGFloat = 0
            _ = CTLineGetTypographicBounds(l, &asc, &desc, nil)
            let midY = y0 + padY + lh * (CGFloat(i) + 0.5)
            // canvas textBaseline 'middle' ≈ baseline at mid + (ascent − descent)/2
            let base = midY + (asc - desc) / 2
            c.saveGState()
            c.translateBy(x: lineX(w) - w / 2, y: base)
            c.scaleBy(x: 1, y: -1)       // CoreText draws y-up
            c.textPosition = .zero
            if lw > 0 {
                c.setLineJoin(.round); c.setLineWidth(lw); c.setStrokeColor(CGColor(gray: 0, alpha: 1))
                c.setTextDrawingMode(.stroke)
                CTLineDraw(l, c)
                c.setTextDrawingMode(.fill)
                c.textPosition = .zero          // CTLineDraw moves the pen to the end of the line
            }
            CTLineDraw(l, c)
            c.restoreGState()
        }
        c.restoreGState()
    }

    /// Size of the item's block in px (for selection handles / hit areas), relative to W.
    static func bounds(_ it: Item, W: CGFloat, H: CGFloat) -> CGRect {
        let fs = CGFloat(it.px) * W / 1080
        let font = BTFonts.ctFont(max(1, fs))
        let lines = wrap(it.upper ? it.text.uppercased() : it.text, font, fs, maxW: W * 0.84)
        let maxW = lines.map { width(line($0, font, fs, CGColor(gray: 1, alpha: 1))) }.max() ?? 1
        let boxed = it.style == "box" || it.style == "soft"
        let bw = maxW + (boxed ? fs * 0.72 : fs * 0.2), bh = CGFloat(lines.count) * fs * 1.16 + (boxed ? fs * 0.24 : fs * 0.1)
        return CGRect(x: W * CGFloat(it.x) - bw / 2, y: H * CGFloat(it.y) - bh / 2, width: bw, height: bh)
    }

    /// A full-frame transparent image of the item (export uses this as a layer's contents).
    static func image(_ it: Item, W: Int, H: Int) -> CGImage? {
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
        draw(c, it, W: CGFloat(W), H: CGFloat(H))
        return c.makeImage()
    }
}

/// The preview drawing of a text item, using the same renderer as export.
struct TextItemView: View {
    let item: TextDraw.Item
    let w: CGFloat
    let h: CGFloat
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { c in TextDraw.draw(c, item, W: size.width, H: size.height) }
        }
        .frame(width: w, height: h)
        .allowsHitTesting(false)
    }
}

/// Draws an animated sticker exactly like the artifact (app.js drawSticker). `t` = timeline seconds.
enum StickerDraw {
    private static func rgb(_ hex: String) -> (CGFloat, CGFloat, CGFloat) {
        let n = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6), radix: 16) ?? 0xFF0000
        return (CGFloat((n >> 16) & 255), CGFloat((n >> 8) & 255), CGFloat(n & 255))
    }
    /// f < 0 darker, > 0 lighter (artifact: shade)
    private static func shade(_ hex: String, _ f: CGFloat) -> CGColor {
        let (r, g, b) = rgb(hex)
        func m(_ v: CGFloat) -> CGFloat { (f < 0 ? v * (1 + f) : v + (255 - v) * f).rounded() / 255 }
        return CGColor(srgbRed: m(r), green: m(g), blue: m(b), alpha: 1)
    }

    /// Seconds into the animation; frames that look the same share a key (for export).
    static func phase(_ s: BTSticker, _ t: Double, fps: Double) -> (a: Double, key: String) {
        let sp = s.spec, a = max(0, t - s.start)
        let k = Int((a * fps).rounded()), ki = Int((sp.intro * fps).rounded())
        if k < ki { return (Double(k) / fps, "i\(k)") }
        if sp.period == 0 { return (sp.intro, "h") }
        let n = max(1, Int((sp.period * fps).rounded())), j = (k - ki) % n
        return (sp.intro + Double(j) * sp.period / Double(n), "p\(j)")
    }

    /// Draws with the sticker's animation `a` seconds in. Context is y-down.
    static func draw(_ c: CGContext, _ it: BTSticker, W: CGFloat, H: CGFloat, a: Double) {
        let sp = it.spec, col = it.color.isEmpty ? sp.color : it.color
        let w = CGFloat(it.w > 0 ? it.w : sp.w) * W, h = w * CGFloat(sp.aspect)
        let ol = w * 0.075
        let sc = max(0.0001, hypot(c.ctm.c, c.ctm.d))
        c.saveGState()
        c.translateBy(x: CGFloat(it.x) * W, y: CGFloat(it.y) * H)
        if it.rotation != 0 { c.rotate(by: CGFloat(it.rotation * .pi / 180)) }
        c.setLineJoin(.round); c.setLineCap(.round)
        let white = CGColor(gray: 1, alpha: 1)
        func shadowed(_ f: () -> Void) {
            c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -w * 0.015 * sc), blur: w * 0.06 * sc, color: CGColor(gray: 0, alpha: 0.35)); f(); c.restoreGState()
        }
        let A = CGFloat(a), pi = CGFloat.pi
        switch sp.kind {
        case "arrow":
            let yo = h * 0.14 * (0.5 - 0.5 * cos(2 * pi * A / CGFloat(sp.period)))
            c.translateBy(x: 0, y: yo - h * 0.07)
            let sw = w * CGFloat(sp.shaft), hh = h * CGFloat(sp.head), top = -h / 2 + ol, bot = h / 2 - ol, hw = w / 2 - ol
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -sw / 2, y: top)); path.addLine(to: CGPoint(x: sw / 2, y: top)); path.addLine(to: CGPoint(x: sw / 2, y: bot - hh))
            path.addLine(to: CGPoint(x: hw, y: bot - hh)); path.addLine(to: CGPoint(x: 0, y: bot)); path.addLine(to: CGPoint(x: -hw, y: bot - hh))
            path.addLine(to: CGPoint(x: -sw / 2, y: bot - hh)); path.closeSubpath()
            shadowed { c.addPath(path); c.setLineWidth(ol * 2); c.setStrokeColor(white); c.strokePath() }
            c.addPath(path); c.setLineWidth(ol * 2); c.setStrokeColor(white); c.strokePath()
            c.saveGState(); c.addPath(path); c.clip()
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [shade(col, -0.45), shade(col, 0), shade(col, 0.12), shade(col, -0.4)] as CFArray, locations: [0, 0.3, 0.6, 1]) {
                c.drawLinearGradient(g, start: CGPoint(x: -hw, y: 0), end: CGPoint(x: hw, y: 0), options: [])
            }
            c.restoreGState()
            c.addPath(path); c.setLineWidth(max(1, w * 0.012)); c.setStrokeColor(shade(col, -0.55)); c.strokePath()
        case "circle":
            let grow = min(1, A / CGFloat(sp.intro)), pul = A > CGFloat(sp.intro) ? 1 + 0.06 * sin(2 * pi * (A - CGFloat(sp.intro)) / CGFloat(sp.period)) : 1
            let R = (w / 2 - ol * 1.6) * pul, end = -pi / 2 + 2 * pi * (1 - pow(1 - grow, 2))
            let arc = CGMutablePath(); arc.addArc(center: .zero, radius: R, startAngle: -pi / 2, endAngle: end, clockwise: false)
            shadowed { c.addPath(arc); c.setLineWidth(ol * 2.4); c.setStrokeColor(white); c.strokePath() }
            c.addPath(arc); c.setLineWidth(ol * 1.2); c.setStrokeColor(shade(col, 0)); c.strokePath()
        case "underline":
            let p = min(1, A / CGFloat(sp.intro)), e = 1 - pow(1 - p, 3), L = w / 2 - ol
            let path = CGMutablePath(); let N = 24
            var i = 0
            while CGFloat(i) <= CGFloat(N) * e {
                let u = CGFloat(i) / CGFloat(N), x = -L + 2 * L * u, y = sin(u * pi * 1.6) * h * 0.12 - u * h * 0.08
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                i += 1
            }
            shadowed { c.addPath(path); c.setLineWidth(h * 0.42); c.setStrokeColor(white); c.strokePath() }
            c.addPath(path); c.setLineWidth(h * 0.24); c.setStrokeColor(shade(col, 0)); c.strokePath()
        case "check":
            let p = min(1, A / CGFloat(sp.intro))
            let pts = [(-0.42, 0.02), (-0.12, 0.34), (0.44, -0.36)].map { CGPoint(x: CGFloat($0.0) * w, y: CGFloat($0.1) * h * 1.1) }
            let l1 = hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y), l2 = hypot(pts[2].x - pts[1].x, pts[2].y - pts[1].y)
            var d = (1 - pow(1 - p, 2)) * (l1 + l2)
            let path = CGMutablePath(); path.move(to: pts[0])
            if d <= l1 { path.addLine(to: CGPoint(x: pts[0].x + (pts[1].x - pts[0].x) * d / l1, y: pts[0].y + (pts[1].y - pts[0].y) * d / l1)) }
            else { path.addLine(to: pts[1]); d -= l1; path.addLine(to: CGPoint(x: pts[1].x + (pts[2].x - pts[1].x) * d / l2, y: pts[1].y + (pts[2].y - pts[1].y) * d / l2)) }
            shadowed { c.addPath(path); c.setLineWidth(w * 0.24); c.setStrokeColor(white); c.strokePath() }
            c.addPath(path); c.setLineWidth(w * 0.13); c.setStrokeColor(shade(col, 0)); c.strokePath()
        default:   // sparkle
            for (x, y, s, ph) in [(-0.18, -0.12, 0.5, 0.0), (0.27, -0.27, 0.3, 0.35), (0.22, 0.26, 0.36, 0.65)] {
                let wave = sin(2 * pi * (A / CGFloat(sp.period) + CGFloat(ph)))
                let tw = 0.55 + 0.45 * (0.5 + 0.5 * wave)
                let r = CGFloat(s) * w * 0.5 * tw
                c.saveGState(); c.translateBy(x: CGFloat(x) * w, y: CGFloat(y) * h); c.rotate(by: 0.25 * wave)
                let path = CGMutablePath()
                for i in 0..<8 {
                    let ang = CGFloat(i) * pi / 4 - pi / 2, rr = i % 2 == 1 ? r * 0.26 : r
                    let pt = CGPoint(x: cos(ang) * rr, y: sin(ang) * rr)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                path.closeSubpath()
                shadowed { c.addPath(path); c.setLineWidth(max(2, w * 0.035)); c.setStrokeColor(white); c.strokePath() }
                c.addPath(path); c.setFillColor(shade(col, 0)); c.fillPath()
                c.restoreGState()
            }
        }
        c.restoreGState()
    }

    /// The sticker's box on the frame (for hit areas and export crops).
    static func box(_ it: BTSticker, W: CGFloat, H: CGFloat) -> CGRect {
        let sp = it.spec, w = CGFloat(it.w > 0 ? it.w : sp.w) * W, h = w * CGFloat(sp.aspect)
        return CGRect(x: CGFloat(it.x) * W - w / 2, y: CGFloat(it.y) * H - h / 2, width: w, height: h)
    }
}

/// A sticker in the preview, animating with the playhead.
struct StickerView: View {
    let s: BTSticker
    let time: Double
    let w: CGFloat
    let h: CGFloat
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { c in StickerDraw.draw(c, s, W: size.width, H: size.height, a: StickerDraw.phase(s, time, fps: 60).a) }
        }
        .frame(width: w, height: h)
        .allowsHitTesting(false)
    }
}
