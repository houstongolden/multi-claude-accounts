import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Recolors Claude's own icon so each account gets the Claude logo in its own color.
enum IconMaker {
    private static var cachedBase: CGImage?
    private static var previewCache: [String: NSImage] = [:]

    /// The largest image in Claude's icon file.
    static func baseImage() -> CGImage? {
        if let cachedBase { return cachedBase }
        let url = URL(fileURLWithPath: Core.sourceAppPath + "/Contents/Resources/electron.icns")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var best: CGImage?
        for index in 0..<CGImageSourceGetCount(source) {
            if let image = CGImageSourceCreateImageAtIndex(source, index, nil), image.width > (best?.width ?? 0) {
                best = image
            }
        }
        cachedBase = best
        return best
    }

    /// Claude's icon with its colored background moved to `color`. The pale logo stays pale.
    static func recolored(to color: NSColor, size: Int) -> CGImage? {
        guard let base = baseImage(),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let target = color.usingColorSpace(.sRGB) else { return nil }
        context.interpolationQuality = .high
        context.draw(base, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let raw = context.data else { return nil }
        let pixels = raw.bindMemory(to: UInt8.self, capacity: size * size * 4)
        let count = size * size

        // Reference: the average of the strongly colored, opaque pixels is the icon's background color.
        var sumS = 0.0, sumV = 0.0, samples = 0.0
        for i in 0..<count {
            let a = Double(pixels[i * 4 + 3]) / 255
            guard a > 0.95 else { continue }
            let (_, s, v) = hsv(Double(pixels[i * 4]) / 255 / a, Double(pixels[i * 4 + 1]) / 255 / a, Double(pixels[i * 4 + 2]) / 255 / a)
            if s > 0.3 { sumS += s; sumV += v; samples += 1 }
        }
        guard samples > 0 else { return context.makeImage() }
        let refS = sumS / samples, refV = sumV / samples

        var th: CGFloat = 0, ts: CGFloat = 0, tv: CGFloat = 0, ta: CGFloat = 0
        target.getHue(&th, saturation: &ts, brightness: &tv, alpha: &ta)
        let satScale = Double(ts) / refS
        let valScale = Double(tv) / refV

        for i in 0..<count {
            let a = Double(pixels[i * 4 + 3]) / 255
            guard a > 0 else { continue }
            let (_, s, v) = hsv(Double(pixels[i * 4]) / 255 / a, Double(pixels[i * 4 + 1]) / 255 / a, Double(pixels[i * 4 + 2]) / 255 / a)
            // How much this pixel belongs to the colored background (1) versus the pale logo or shadow (0).
            let weight = min(1, s / refS)
            let newS = min(1, s * satScale)
            let newV = min(1, v * (1 + (valScale - 1) * weight))
            let (r, g, b) = rgb(Double(th), newS, newV)
            pixels[i * 4] = UInt8(max(0, min(255, r * a * 255)))
            pixels[i * 4 + 1] = UInt8(max(0, min(255, g * a * 255)))
            pixels[i * 4 + 2] = UInt8(max(0, min(255, b * a * 255)))
        }
        return context.makeImage()
    }

    /// Writes a full .icns file for the Finder, Dock and app switcher.
    @discardableResult
    static func writeICNS(color: NSColor, to url: URL) -> Bool {
        guard let large = recolored(to: color, size: 1024) else { return false }
        return writeICNS(image: large, to: url)
    }

    /// The controller's own icon: an orange sunburst in front of two small bot badges, on a dark rounded square.
    @discardableResult
    static func writeGroupICNS(to url: URL) -> Bool {
        guard let large = groupIcon(size: 1024) else { return false }
        return writeICNS(image: large, to: url)
    }

    static func groupIcon(size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let u = CGFloat(size) / 1024
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
        // The standard Mac icon shape: an 824-point rounded square on a 1024-point canvas.
        let plate = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
        let shape = CGPath(roundedRect: plate, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 22 * u, color: CGColor(gray: 0, alpha: 0.3))
        c.addPath(shape); c.setFillColor(rgb(0.13, 0.13, 0.16)); c.fillPath()
        c.restoreGState()
        c.saveGState(); c.addPath(shape); c.clip()
        if let g = CGGradient(colorsSpace: space, colors: [rgb(0.22, 0.22, 0.27), rgb(0.09, 0.09, 0.11)] as CFArray, locations: [0, 1]) {
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: plate.maxY), end: CGPoint(x: 0, y: plate.minY), options: [])
        }
        c.restoreGState()

        func badge(_ rect: CGRect, fill: CGColor, angle: CGFloat, draw: (CGRect) -> Void) {
            c.saveGState()
            c.translateBy(x: rect.midX, y: rect.midY); c.rotate(by: angle); c.translateBy(x: -rect.midX, y: -rect.midY)
            c.setShadow(offset: CGSize(width: 0, height: -6 * u), blur: 16 * u, color: CGColor(gray: 0, alpha: 0.45))
            c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.24, cornerHeight: rect.width * 0.24, transform: nil))
            c.setFillColor(fill); c.fillPath()
            c.setShadow(offset: .zero, blur: 0, color: nil)
            draw(rect)
            c.restoreGState()
        }
        // Back left: a pixel-style mascot on a warm sand badge.
        badge(CGRect(x: 190 * u, y: 520 * u, width: 300 * u, height: 300 * u), fill: rgb(0.93, 0.85, 0.74), angle: 0.16) { r in
            let px = r.width / 10
            let cells = [(2,6),(3,6),(4,6),(5,6),(6,6),(7,6),(2,5),(7,5),(2,4),(3,4),(4,4),(5,4),(6,4),(7,4),(1,5),(8,5),(3,3),(6,3),(3,2),(6,2)]
            c.setFillColor(rgb(0.80, 0.42, 0.30))
            for (x, y) in cells { c.fill(CGRect(x: r.minX + CGFloat(x) * px, y: r.minY + CGFloat(y) * px, width: px, height: px)) }
            c.setFillColor(rgb(0.15, 0.12, 0.12))
            c.fill(CGRect(x: r.minX + 3 * px, y: r.minY + 5 * px, width: px, height: px))
            c.fill(CGRect(x: r.minX + 6 * px, y: r.minY + 5 * px, width: px, height: px))
        }
        // Back right: a dark badge with a hexagon outline.
        badge(CGRect(x: 540 * u, y: 540 * u, width: 290 * u, height: 290 * u), fill: rgb(0.20, 0.21, 0.26), angle: -0.14) { r in
            let path = CGMutablePath()
            for i in 0..<6 {
                let a = CGFloat(i) * .pi / 3 + .pi / 6
                let p = CGPoint(x: r.midX + cos(a) * r.width * 0.3, y: r.midY + sin(a) * r.width * 0.3)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
            c.addPath(path); c.setStrokeColor(rgb(0.62, 0.66, 0.78)); c.setLineWidth(r.width * 0.07); c.setLineJoin(.round); c.strokePath()
            c.setFillColor(rgb(0.62, 0.66, 0.78))
            c.fillEllipse(in: CGRect(x: r.midX - r.width * 0.07, y: r.midY - r.width * 0.07, width: r.width * 0.14, height: r.width * 0.14))
        }
        // Front: an orange sunburst of tapered rays.
        let center = CGPoint(x: 512 * u, y: 400 * u)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -8 * u), blur: 24 * u, color: CGColor(gray: 0, alpha: 0.5))
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.setFillColor(rgb(0.85, 0.47, 0.34))
        let rays = 12
        for i in 0..<rays {
            let a = CGFloat(i) / CGFloat(rays) * 2 * .pi + 0.13
            let len = (i % 2 == 0 ? 250 : 205) * u, w = 30 * u
            let ray = CGMutablePath()
            ray.move(to: CGPoint(x: 0, y: -w)); ray.addLine(to: CGPoint(x: len - w, y: -w * 0.55))
            ray.addArc(center: CGPoint(x: len - w, y: 0), radius: w * 0.55, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            ray.addLine(to: CGPoint(x: 0, y: w)); ray.closeSubpath()
            var t = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: a)
            if let p = ray.copy(using: &t) { c.addPath(p); c.fillPath() }
        }
        c.fillEllipse(in: CGRect(x: center.x - 60 * u, y: center.y - 60 * u, width: 120 * u, height: 120 * u))
        c.endTransparencyLayer()
        c.restoreGState()
        return c.makeImage()
    }

    private static func writeICNS(image large: CGImage, to url: URL) -> Bool {
        let sizes = [16, 32, 128, 256, 512, 1024]
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.icns.identifier as CFString, sizes.count, nil) else { return false }
        for size in sizes {
            guard let scaled = resized(large, to: size) else { return false }
            CGImageDestinationAddImage(destination, scaled, nil)
        }
        return CGImageDestinationFinalize(destination)
    }

    /// Small recolored icon for lists and the color picker preview.
    static func preview(hex: String, points: CGFloat = 64) -> NSImage {
        if let hit = previewCache[hex] { return hit }
        let image: NSImage
        if let cg = recolored(to: NSColor(hex: hex), size: 256) {
            image = NSImage(cgImage: cg, size: NSSize(width: points, height: points))
        } else {
            image = NSWorkspace.shared.icon(forFile: Core.sourceAppPath)
        }
        previewCache[hex] = image
        return image
    }

    /// Colored letter for the menu bar: which account is in front.
    static func badge(letter: String, hex: String) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor(hex: hex).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 4.5, yRadius: 4.5).fill()
            let text = NSAttributedString(string: letter, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.white,
            ])
            let bounds = text.size()
            text.draw(at: NSPoint(x: (rect.width - bounds.width) / 2, y: (rect.height - bounds.height) / 2))
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func resized(_ image: CGImage, to size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        return context.makeImage()
    }

    private static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let r = min(1, r), g = min(1, g), b = min(1, b)
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            if maxC == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }

    private static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let i = floor(h * 6), f = h * 6 - i
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch Int(i) % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}

extension NSColor {
    convenience init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))).scanHexInt64(&value)
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}
