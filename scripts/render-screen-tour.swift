// Original illustration for the ScreenPilot README. This is an offline tool.
// Each chapter uses the same fixed camera. All values are in output pixels.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let chinese = CommandLine.arguments.contains("--zh")
let width = 1440, height = 320
let chapter = 88, count = 4 * chapter
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let mint = 0x81f1cf, ink = 0x0a161e, white = 0xf5fffc
typealias Rect = CGRect
typealias Point = CGPoint

func color(_ code: Int, _ opacity: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        Double(code >> 16) / 255, Double((code >> 8) & 255) / 255, Double(code & 255) / 255, opacity
    ])!
}
func context(_ scale: Int) -> CGContext {
    CGContext(data: nil, width: width * scale, height: height * scale,
              bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func ease(_ x: Double) -> Double {
    let u = min(1, max(0, x))
    return u * u * u * (u * (6 * u - 15) + 10)
}
func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { ease((t - a) / (b - a)) }

struct Artwork {
    let g: CGContext
    func layer(_ alpha: Double = 1, _ body: () -> Void) {
        guard alpha > 0.001 else { return }
        g.saveGState()
        if alpha < 1 { g.setAlpha(alpha); g.beginTransparencyLayer(auxiliaryInfo: nil) }
        body()
        if alpha < 1 { g.endTransparencyLayer() }
        g.restoreGState()
    }
    func shape(_ rect: Rect, _ radius: Double) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func box(_ r: Rect, _ radius: Double, _ hex: Int, _ a: Double = 1) {
        g.addPath(shape(r, radius))
        g.setFillColor(color(hex, a))
        g.fillPath()
    }
    func border(_ r: Rect, _ radius: Double, _ hex: Int, _ w: Double, _ a: Double = 1) {
        g.addPath(shape(r, radius))
        g.setStrokeColor(color(hex, a)); g.setLineWidth(w)
        g.strokePath()
    }
    func circle(_ x: Double, _ y: Double, _ r: Double, _ code: Int, _ a: Double = 1) {
        g.setFillColor(color(code, a))
        g.fillEllipse(in: Rect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func poly(_ points: [(Double, Double)], _ hex: Int, _ a: Double = 1) {
        g.addLines(between: points.map { Point(x: $0.0, y: $0.1) })
        g.closePath()
        g.setFillColor(color(hex, a)); g.fillPath()
    }
    func shade(_ r: Rect, _ codes: [Int], horizontal: Bool = false, radius: Double = 0) {
        layer {
            g.addPath(shape(r, radius)); g.clip()
            let ramp = CGGradient(colorsSpace: space, colors: codes.map { color($0) } as CFArray, locations: nil)!
            g.drawLinearGradient(ramp, start: r.origin,
                end: horizontal ? Point(x: r.maxX, y: r.minY) : Point(x: r.minX, y: r.maxY), options: [])
        }
    }
    func glow(_ x: Double, _ y: Double, _ radius: Double, _ hex: Int, _ a: Double) {
        let gradient = CGGradient(colorsSpace: space, colors: [color(hex, a), color(hex, 0)] as CFArray, locations: nil)!
        let center = Point(x: x, y: y)
        g.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center,
                             endRadius: radius, options: [])
    }
    func text(_ str: String, _ x: Double, _ y: Double, _ size: Double, _ weight: NSFont.Weight,
              _ hex: Int, center: Bool = false, kern: Double = 0, mono: Bool = false) {
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                        : NSFont.systemFont(ofSize: size, weight: weight)
        let s = NSAttributedString(string: str, attributes: [
            .font: font, .kern: kern, .foregroundColor: NSColor(cgColor: color(hex))!])
        let m = s.size()
        s.draw(at: Point(x: x - (center ? m.width * 0.5 : 0), y: y - m.height * 0.5))
    }

    func backdrop() {
        shade(Rect(x: 0, y: 0, width: width, height: height), [0x0b1923, 0x102530, 0x0e232c], horizontal: true)
        glow(880, 315, 530, 0x226761, 0.64)
        glow(1390, 210, 365, 0x313658, 0.62)
        for index in 0..<9 {
            let i = Double(index)
            g.move(to: Point(x: 260 + i * 8, y: 365))
            g.addCurve(to: Point(x: 810, y: -30),
                       control1: Point(x: 610 + i * 8, y: 295 - i * 7),
                       control2: Point(x: 425 + i * 20, y: 70 - i * 16))
            g.move(to: Point(x: 1080, y: 178 + i * 7))
            g.addCurve(to: Point(x: 1490, y: -45 + i * 7),
                       control1: Point(x: 1400 - i * 7, y: 175 + i * 4),
                       control2: Point(x: 1270 + i * 14, y: -35 + i * 15))
            g.setStrokeColor(color(0x70e7c6, 0.105)); g.setLineWidth(1); g.strokePath()
        }
        layer {
            g.translateBy(x: 984, y: 287); g.scaleBy(x: 1, y: 0.068)
            glow(0, 0, 525, 0x03090e, 0.88)
        }
        layer {
            g.translateBy(x: 53, y: 42)
            border(Rect(x: 14, y: 0, width: 32, height: 24), 4, 0x458c86, 3)
            let front = Rect(x: 0, y: 7, width: 38, height: 26)
            box(front, 4, ink); border(front, 4, mint, 3)
            box(Rect(x: 17.5, y: 33, width: 3, height: 6), 1, mint)
            box(Rect(x: 11, y: 38, width: 16, height: 2.6), 1.3, mint)
            poly([(15, 15), (28, 20.6), (22, 22.4), (19, 28)], mint)
        }
        text(chinese ? "屏幕管家" : "ScreenPilot", 114, 61, 27, .semibold, mint, kern: -0.35)
    }

    func captions(_ scene: Int, _ t: Double) {
        let labels = chinese ? [
            ("逐屏调光", "拖动滑块，亮度实时变化"),
            ("切换主机", "在 Mac 与 Windows 之间切换"),
            ("仅用内置屏", "暂停外屏输出，保留内置屏"),
            ("恢复多屏布局", "按下快捷键，重新连接屏幕")
        ] : [
            ("Live brightness", "Drag to dim a single display."),
            ("Switch inputs", "Move between Mac and Windows."),
            ("Laptop only", "Pause external displays."),
            ("Restore screens", "One shortcut brings them back.")
        ]
        let fade = ramp(t, 72, 87)
        for i in 0...1 {
            let a = i == 0 ? 1 - ramp(t, 71, 80) : ramp(t, 79, 87)
            let (title, sub) = labels[(scene + i) % 4]
            let shift = (Double(i) - fade) * 42
            layer(a) {
                text(title, 51, 141 + shift, 54, .bold, white, kern: chinese ? 0 : -1.6)
                text(sub, 53, 205 + shift, chinese ? 26 : 25, .medium, 0xb6d4d6, kern: 0.1)
            }
        }
        let travel = (Double(scene) + t / Double(chapter)) / 4
        for i in 0..<4 {
            let x = Double(i) * 66 + 54
            let track = Rect(x: x, y: 267, width: 56, height: 5)
            box(track, 2.5, 0x325057)
            let filled = min(1, max(0, travel * 4 - Double(i)))
            if filled > 0 {
                box(Rect(x: x, y: 267, width: 5 + 51 * filled, height: 5), 2.5, mint, 1 - (scene == 3 ? fade : 0))
            }
        }
        circle(56.5 + 66 * Double(scene) + 51 * t / Double(chapter), 269.5, 4.4, mint, 1 - fade)
        circle(56.5 + 66 * Double((scene + 1) % 4), 269.5, 4.4, mint, fade)
    }

    // Each wallpaper is built from the same lake at a different time of day.
    // Draw in one coordinate system, cropping the sides on the portrait screen.
    func wallpaper(_ screen: Rect, _ variant: Int) {
        let skies = [
            [0x26879d, 0x88e6ce, 0xf9edb2], [0x283968, 0x777fd1, 0xfdada1],
            [0xa2476c, 0xff926d, 0xffe5a1], [0x283991, 0x577de7, 0xaddffe]
        ]
        let ridges = [
            [0x67b9ae, 0x308f8d, 0x116372, 0x0a4354, 0x062839],
            [0x9281b8, 0x635e9e, 0x393f7a, 0x252b58, 0x131f3e],
            [0xef9987, 0xc76871, 0x8f4968, 0x553958, 0x302643],
            [0x739cff, 0x4366c9, 0x273fa6, 0x162f77, 0x112857]
        ]
        let palette = ridges[variant]
        layer {
            g.addPath(shape(screen, 4.5)); g.clip()
            g.translateBy(x: screen.midX, y: screen.minY)
            let flip = variant == 3 || variant == 2
            g.scaleBy(x: (flip ? -1 : 1) * max(screen.width / 400, screen.height / 220), y: screen.height / 220)
            g.translateBy(x: -200, y: 0)
            shade(Rect(x: 0, y: 0, width: 400, height: 139), skies[variant])
            let sx = variant == 1 ? 181.0 : variant == 2 ? 149.0 : 260.0
            let sy = variant == 1 ? 51.0 : 66.0
            let sun = variant == 1 || variant == 3 ? 0xfffaff : 0xfff5c0
            glow(sx, sy, 92, sun, 0.50)
            circle(sx, sy, variant == 1 ? 15 : 25, sun)
            if variant == 1 || variant == 3 {
                for i in 0..<54 {
                    circle(Double((i * 89 + 65) % 389), Double((i * 73 + 7) % 89), i % 5 == 0 ? 1.1 : 0.62, white, 0.8)
                }
            }
            for (x, y, w) in [(106.0, 60.0, 77.0), (52, 48, 42), (84, 65, 56), (314, 39, 52), (322, 42, 18)] {
                poly([(x, y), (x + w * 0.6, y - 2), (x + w, y)], white, 0.46)
            }
            let points: [[(Double, Double)]] = [
                [(0, 86), (59, 60), (101, 93), (117, 86), (134, 96), (175, 71), (187, 80), (194, 76),
                 (234, 97), (259, 109), (292, 93), (331, 70), (370, 87), (400, 55)],
                [(0, 49), (49, 72), (61, 70), (95, 92), (107, 90), (122, 101), (159, 112), (185, 100),
                 (208, 107), (222, 104), (252, 117), (298, 99), (309, 100), (355, 77), (400, 63)],
                [(0, 66), (24, 71), (41, 82), (84, 95), (100, 106), (146, 118), (157, 117), (191, 133),
                 (224, 129), (245, 136), (285, 127), (325, 108), (359, 103), (400, 76)]
            ]
            for (i, peaks) in points.enumerated() {
                poly(peaks + [(400, 140), (0, 140)], palette[i])
                if i == 0 {
                    poly([(175, 71), (187, 80), (194, 76), (234, 97), (193, 81), (184, 84)], sun, 0.47)
                }
            }
            shade(Rect(x: 0, y: 135, width: 400, height: 85), [skies[variant][2], skies[variant][0], palette[3]])
            for i in 0..<56 {
                let y = 136 + (i * 13) % 59
                let x = Double((i * 83 + 48) % 390)
                box(Rect(x: x, y: Double(y), width: Double(i % 17 + 4), height: 0.8), 0.4, sun, 0.5)
            }
            for i in 0..<13 {
                let w = 6.0 + Double((7 * i + 8) % 29)
                box(Rect(x: sx - w / 2, y: 136 + Double(i * 2), width: w, height: 1.3), 0.65, sun, 0.9)
            }
            // A wooded shoreline, with a few taller trees framing the glass.
            for side in 0..<2 {
                layer {
                    if side == 1 { g.translateBy(x: 400, y: 0); g.scaleBy(x: -1, y: 1) }
                    let reach = side == 0 ? 213.0 : 112.0
                    let top = side == 0 ? 87.0 : 113.0
                    poly([(0, top), (reach * 0.4, 124), (reach * 0.85, 139), (reach, 145), (0, 153)], palette[3])
                    for i in 0..<43 {
                        let p = Double(i) / 46, x = p * reach
                        let h = (1.2 - p) * Double(4 + (5 * i + 2) % 12)
                        let y = top + (146 - top) * sqrt(p)
                        poly([(x - h * 0.27, y + 2), (x, y - h), (x + h * 0.27, y + 2)], palette[3])
                    }
                    let slope = side == 0 ? 105.0 : 56.0
                    poly([(0, slope), (30, slope + 32), (42, 150), (92, 174), (228, 217), (240, 220), (0, 220)], palette[4])
                    for (x, y, h) in [(13.0, 175.0, 98.0), (32, 168, 69), (46, 180, 50), (61, 182, 31),
                                       (72, 182, 42), (97, 201, 35), (108, 192, 19), (126, 209, 27)] {
                        let size = h * (side == 1 ? 0.87 : 1)
                        for j in 0...3 {
                            let k = Double(j) * 0.22
                            let w = (k * 0.12 + 0.107) * size
                            let v = y - size + k * size
                            poly([(x - w, v + size * 0.41), (x, v), (x + w, v + size * 0.41)], palette[4])
                        }
                    }
                }
            }
        }
    }
    func stand(_ r: Rect) {
        shade(Rect(x: r.midX - 22, y: r.maxY - 5, width: 44, height: 286 - r.maxY),
              [0x1c2832, 0x87999d, 0xc3ced1])
        let x = r.midX
        poly([(x - 25, 275), (x + 25, 275), (x + 58, 281), (x - 58, 281)], 0xb6c4c8)
        box(Rect(x: x - 59, y: 280, width: 118, height: 3.5), 1.75, 0x748990)
    }
    func device(_ r: Rect, variant: Int, light: Double = 1, wipe: Double = 0, laptop: Bool = false) {
        if !laptop { stand(r) }
        layer {
            g.setShadow(offset: CGSize(width: 1, height: -6), blur: 16, color: color(0x030b16, 0.57))
            box(r, 10, 0x050c13)
        }
        border(r, 10, 0x859aa3, 1.4)
        let inner = r.insetBy(dx: 7, dy: 7)
        box(inner, 4, 0x0b131d)
        layer(light) {
            wallpaper(inner, variant)
            if wipe > 0 {
                layer {
                    g.clip(to: Rect(x: inner.minX, y: inner.minY, width: inner.width * wipe, height: inner.height))
                    wallpaper(inner, 3)
                }
            }
        }
        if laptop {
            box(Rect(x: r.midX - 22, y: r.minY + 2, width: 44, height: 12), 3, 0x050c13)
            let base = Rect(x: r.minX - 15, y: r.maxY - 4, width: r.width + 30, height: 10)
            shade(base, [0xe0eaec, 0x98a8b2, 0x647981], radius: 5)
            box(Rect(x: r.midX - 29, y: base.minY, width: 58, height: 3), 1.5, 0x7f9097)
        } else {
            circle(r.maxX - 18, r.maxY - 3.6, 1.25, light > 0.1 ? mint : 0xffb75a)
        }
    }

    func glass(_ r: Rect) {
        layer {
            g.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: color(0x000813, 0.40))
            box(r, r.height / 2, 0x10252e, 0.94)
        }
        border(r, r.height / 2, 0xe1ffff, 1.2, 0.4)
    }
    func controls(_ scene: Int, _ t: Double) {
        func opacity(_ index: Int) -> Double {
            if scene == index { return 1 - ramp(t, 71, 80) }
            return (scene + 1) % 4 == index ? ramp(t, 79, 87) : 0
        }
        let dim = scene == 0 ? ramp(t, 8, 34) - ramp(t, 41, 70) : 0
        let input = scene == 1 ? ramp(t, 9, 27) - ramp(t, 53, 70) : 0
        let shut = scene == 2 ? ramp(t, 12, 36) : scene == 3 ? 1 - ramp(t, 21, 46) : 0
        let portrait = scene == 2 ? ramp(t, 6, 27) : scene == 3 ? 1 - ramp(t, 15, 39) : 0
        let main = Rect(x: 709, y: 26, width: 427, height: 237)
        device(Rect(x: 540, y: 44, width: 151, height: 219), variant: 1, light: 1 - portrait)
        device(main, variant: 0, light: 1 - max(shut, 0.66 * dim), wipe: input)
        device(Rect(x: 1098, y: 124, width: 286, height: 161), variant: 2, laptop: true)

        layer(opacity(0)) {
            let level = 0.78 - 0.46 * dim
            g.translateBy(x: main.midX, y: main.midY + 40)
            glass(Rect(x: -148, y: -27, width: 296, height: 54))
            circle(-119, 0, 7, white)
            for j in 0..<8 {
                let angle = Double(j) * .pi / 4
                circle(-119 + 12 * cos(angle), 12 * sin(angle), 1.65, white)
            }
            let w = 165.0 * level
            box(Rect(x: -90, y: -4, width: 165, height: 8), 4, 0x546c76)
            box(Rect(x: -90, y: -4, width: w, height: 8), 4, mint)
            circle(-90 + w, 0, 10.4, white)
            text("\(Int((level * 100).rounded()))%", 109, 0, 19, .semibold, white, center: true, mono: true)
            let pressed = scene == 0 ? ramp(t, 0, 9) - ramp(t, 62, 72) : 0
            layer {
                g.translateBy(x: -87 + w + 7 * (1 - pressed), y: 6 + 8 * (1 - pressed))
                let arrow = [(0.0, 0.0), (2, 23), (8, 17), (13, 26), (17, 24), (12, 15), (20, 14)]
                g.addLines(between: arrow.map { Point(x: $0.0, y: $0.1) }); g.closePath()
                g.setLineJoin(.round); g.setLineWidth(3.6)
                g.setStrokeColor(color(ink)); g.strokePath()
                poly(arrow, white)
            }
        }
        layer(opacity(1)) {
            g.translateBy(x: main.midX, y: main.midY + 40)
            glass(Rect(x: -125, y: -27, width: 250, height: 54))
            let selected = Rect(x: -119 + 106 * input, y: -21, width: 104 + 28 * input, height: 42)
            for c in [white, ink] {
                if c == ink { g.addPath(shape(selected, 21)); g.clip(); g.setFillColor(color(mint)); g.fill(selected) }
                text("Mac", -67, 0, 20, .semibold, c, center: true)
                text("Windows", 53, 0, 20, .semibold, c, center: true)
            }
        }
        let focus = opacity(2)
        layer(focus) {
            g.translateBy(x: 1241, y: 222)
            glass(Rect(x: -77, y: -20, width: 154, height: 40))
            circle(-53, 0, 5, mint)
            text(chinese ? "仅用内置屏" : "Laptop only", 9, -0.5, 17, .semibold, white, center: true)
        }
        layer(opacity(3)) {
            g.translateBy(x: main.midX, y: main.midY)
            glass(Rect(x: -126, y: -36, width: 252, height: 72))
            for (i, key) in ["⌃", "⌥", "⌘", "R"].enumerated() {
                let p = t - Double(i) * 2
                let press = scene == 3 ? ramp(p, 1, 9) - ramp(p, 21, 30) : 0
                let x = (Double(i) - 1.5) * 55.0
                let keycap = Rect(x: x - 23, y: -24 + press * 4, width: 46, height: 46)
                box(keycap.offsetBy(dx: 0, dy: 3), 9, 0x4f6970)
                box(keycap, 9, white)
                box(keycap, 9, mint, press)
                text(key, x, keycap.midY, 25, .semibold, ink, center: true)
            }
        }
    }
}

func frame(_ i: Int) -> CGImage {
    let hi = context(2)
    hi.translateBy(x: 0, y: Double(height * 2))
    hi.scaleBy(x: 2, y: -2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: hi, flipped: true)
    let art = Artwork(g: hi)
    let scene = (i / chapter) % 4, time = Double(i % chapter)
    art.backdrop()
    art.captions(scene, time)
    art.controls(scene, time)
    NSGraphicsContext.restoreGraphicsState()
    let out = context(1)
    out.interpolationQuality = .high
    out.draw(hi.makeImage()!, in: Rect(x: 0, y: 0, width: width, height: height))
    if CommandLine.arguments.contains("--palette") {
        // Anchor the 4×4 ordered pattern to the sky rather than diffusing
        // error between distant, unrelated pixels (which flickers in GIFs).
        let bayer = [-8, 0, -6, 2, 4, -4, 6, -2, -5, 3, -7, 1, 7, -1, 5, -3]
        let pixels = out.data!.assumingMemoryBound(to: UInt8.self)
        for (x0, y0, w, h) in [(547, 51, 137, 114), (716, 33, 413, 117), (1105, 131, 272, 83)] {
            for y in y0..<(y0 + h) {
                for x in x0..<(x0 + w) {
                    let p = y * out.bytesPerRow + x * 4
                    let bright = Int(pixels[p]) + Int(pixels[p+1]) + Int(pixels[p+2])
                    if bright < 200 { continue }
                    let offset = bayer[(y % 4) * 4 + x % 4] * min(1_000, (bright - 200) * 5) / 1_000
                    for c in p..<(p+3) { pixels[c] = UInt8(clamping: Int(pixels[c]) + offset) }
                }
            }
        }
    }
    return out.makeImage()!
}

let arguments = CommandLine.arguments.filter { $0 != "--palette" && $0 != "--zh" }
precondition(arguments.count >= 2, "render-screen-tour OUTPUT_DIRECTORY [FRAME ...]")
let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let indices = arguments.count == 2 ? Array(0..<count) : arguments.dropFirst(2).map { Int($0)! }
for i in indices {
    autoreleasepool {
        let file = folder.appendingPathComponent(String(format: "%03d.png", i))
        let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, frame(i), nil)
        precondition(CGImageDestinationFinalize(dest))
    }
}
