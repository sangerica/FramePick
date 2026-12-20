import Foundation
import CoreGraphics
import CoreImage
import Vision

// MARK: - Crop & straighten

struct CropSettings: Codable, Equatable {
    var aspect: CropAspect = .original
    /// Normalised rectangle in the straightened image, top-left origin.
    var rect = CGRect(x: 0, y: 0, width: 1, height: 1)
    var angle: Double = 0          // degrees, -15...15
    var isIdentity: Bool { rect == CGRect(x: 0, y: 0, width: 1, height: 1) && angle == 0 }
    var key: String { "\(aspect.rawValue)-\(rect.minX)-\(rect.minY)-\(rect.width)-\(rect.height)-\(angle)" }

    /// Largest centred rectangle of `aspect` (or the whole frame), shrunk so straightening leaves no empty corners.
    static func centred(aspect: CropAspect, angle: Double, imageAspect: Double) -> CGRect {
        let a = abs(angle) * .pi / 180
        let zoom = cos(a) + sin(a) * max(imageAspect, 1 / imageAspect)
        var w = 1.0 / zoom, h = 1.0 / zoom
        if let r = aspect.ratio {
            let rn = r / imageAspect        // wanted width/height in normalised units
            if rn > w / h { h = w / rn } else { w = h * rn }
        }
        return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }
}

// MARK: - Faces (for "lumină pe fețe" and "netezire piele")

enum FaceMask {
    /// Face rectangles, normalised, top-left origin.
    static func detect(_ img: CIImage) -> [CGRect] {
        let side = max(img.extent.width, img.extent.height)
        let small = side > 1536 ? Renderer.shared.scaled(img, to: Double(img.extent.width * 1536 / side)) : img
        guard let cg = Renderer.shared.ctx.createCGImage(small, from: small.extent, format: .RGBA8, colorSpace: Renderer.shared.srgb) else { return [] }
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).map { r in
            let b = r.boundingBox
            return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
    }

    /// Soft white ellipses over the faces (a face box covers eyes to chin, so it is widened for forehead and cheeks).
    static func image(faces: [CGRect], ext: CGRect) -> CIImage {
        var img = CIImage(color: .black).cropped(to: ext)
        for f in faces {
            let c = CGPoint(x: ext.minX + f.midX * ext.width, y: ext.minY + (1 - (f.midY - f.height * 0.08)) * ext.height)
            let rx = f.width * ext.width * 0.85, ry = f.height * ext.height
            let unit = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": 45, "inputRadius1": 100,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])!.outputImage!
            let e = unit.transformed(by: CGAffineTransform(scaleX: rx / 100, y: ry / 100).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
            img = e.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: img])
        }
        return img.cropped(to: ext)
    }
}

// MARK: - Tone curve

struct CurvePoint: Codable, Equatable { var x: Double; var y: Double }

struct ToneCurve: Codable, Equatable {
    static let identity = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    var master = ToneCurve.identity
    var red = ToneCurve.identity
    var green = ToneCurve.identity
    var blue = ToneCurve.identity

    var isIdentity: Bool { master == ToneCurve.identity && red == ToneCurve.identity && green == ToneCurve.identity && blue == ToneCurve.identity }

    /// Ready-made shapes for people who do not want to draw a curve.
    static let presets: [(String, [CurvePoint])] = [
        ("Liniar", identity),
        ("Contrast ușor", [.init(x: 0, y: 0), .init(x: 0.25, y: 0.21), .init(x: 0.75, y: 0.79), .init(x: 1, y: 1)]),
        ("Contrast puternic", [.init(x: 0, y: 0), .init(x: 0.25, y: 0.17), .init(x: 0.75, y: 0.84), .init(x: 1, y: 1)]),
        ("Mat (film)", [.init(x: 0, y: 0.07), .init(x: 0.25, y: 0.25), .init(x: 0.75, y: 0.76), .init(x: 1, y: 0.95)]),
        ("Mai luminos", [.init(x: 0, y: 0), .init(x: 0.5, y: 0.58), .init(x: 1, y: 1)]),
        ("Mai întunecat", [.init(x: 0, y: 0), .init(x: 0.5, y: 0.43), .init(x: 1, y: 1)]),
    ]

    /// Fritsch–Carlson monotone cubic sampled to a table: never overshoots, so tones never invert.
    static func table(_ pts: [CurvePoint], size: Int = 1024) -> [Double] {
        let p = pts.sorted { $0.x < $1.x }
        guard p.count >= 2 else { return (0..<size).map { Double($0) / Double(size - 1) } }
        let n = p.count
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (p[i + 1].y - p[i].y) / max(p[i + 1].x - p[i].x, 1e-6) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        if n > 2 { for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 } }
        for i in 0..<(n - 1) {
            if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
            let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        var out = [Double](repeating: 0, count: size)
        var k = 0
        for j in 0..<size {
            let x = Double(j) / Double(size - 1)
            if x <= p[0].x { out[j] = p[0].y; continue }
            if x >= p[n - 1].x { out[j] = p[n - 1].y; continue }
            while k < n - 2 && x > p[k + 1].x { k += 1 }
            let h = p[k + 1].x - p[k].x, t = (x - p[k].x) / h, t2 = t * t, t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * p[k].y + (t3 - 2 * t2 + t) * h * m[k] + (-2 * t3 + 3 * t2) * p[k + 1].y + (t3 - t2) * h * m[k + 1]
            out[j] = min(max(y, 0), 1)
        }
        return out
    }

    /// `self` applied after `first`, as one curve (used when a photo's curve is saved into a style).
    func after(_ first: ToneCurve) -> ToneCurve {
        func compose(_ a: [CurvePoint], _ b: [CurvePoint]) -> [CurvePoint] {
            let ta = ToneCurve.table(a), tb = ToneCurve.table(b)
            return stride(from: 0.0, through: 1.0, by: 0.125).map { x in
                CurvePoint(x: x, y: CurveTables.look(tb, CurveTables.look(ta, x)))
            }
        }
        if first.isIdentity { return self }
        if isIdentity { return first }
        return ToneCurve(master: compose(first.master, master), red: compose(first.red, red),
                         green: compose(first.green, green), blue: compose(first.blue, blue))
    }
}

struct CurveTables {
    let m: [Double], r: [Double], g: [Double], b: [Double]
    init(_ c: ToneCurve) { m = ToneCurve.table(c.master); r = ToneCurve.table(c.red); g = ToneCurve.table(c.green); b = ToneCurve.table(c.blue) }
    @inline(__always) static func look(_ t: [Double], _ x: Double) -> Double {
        let f = min(max(x, 0), 1) * Double(t.count - 1)
        let i = Int(f), j = min(i + 1, t.count - 1)
        return t[i] + (t[j] - t[i]) * (f - Double(i))
    }
    @inline(__always) func apply(_ e: V3) -> V3 {
        let a = V3(CurveTables.look(m, e.x), CurveTables.look(m, e.y), CurveTables.look(m, e.z))
        return V3(CurveTables.look(r, a.x), CurveTables.look(g, a.y), CurveTables.look(b, a.z))
    }
}

// MARK: - Colour wheels (3-way grading + global)

struct WheelValue: Codable, Equatable {
    var hue: Double = 60     // OkLab hue, degrees
    var sat: Double = 0      // 0...1 (distance from the centre of the wheel)
    var lum: Double = 0      // -1...1
}

struct ColorWheels: Codable, Equatable {
    var shadows = WheelValue(hue: 240)
    var mids = WheelValue()
    var highs = WheelValue()
    var global = WheelValue()
    var balance: Double = 0
    var isZero: Bool { shadows.sat == 0 && shadows.lum == 0 && mids.sat == 0 && mids.lum == 0 && highs.sat == 0 && highs.lum == 0 && global.sat == 0 && global.lum == 0 && balance == 0 }
}

/// Adds two (hue, amount) pushes as vectors, so a photo's wheel can be stacked on the style's wheel.
func addHueSat(_ h1: Double, _ s1: Double, _ h2: Double, _ s2: Double) -> (Double, Double) {
    let x = s1 * cos(h1 * .pi / 180) + s2 * cos(h2 * .pi / 180)
    let y = s1 * sin(h1 * .pi / 180) + s2 * sin(h2 * .pi / 180)
    let s = (x * x + y * y).squareRoot()
    if s < 1e-6 { return (h1, 0) }
    var h = atan2(y, x) * 180 / .pi
    if h < 0 { h += 360 }
    return (h, min(s, 1))
}

// MARK: - Per-photo settings helpers

extension FrameOffsets {
    /// Effective look for this photo: the style plus this photo's own changes. (The photo's curve is applied separately, after the style's.)
    func applied(to l: LookSettings) -> LookSettings {
        var o = l
        o.contrast = clampD(o.contrast + contrast, -1, 1)
        o.highlights = clampD(o.highlights + highlights, -1, 1)
        o.shadows = clampD(o.shadows + shadows, -1, 1)
        o.vibrance = clampD(o.vibrance + vibrance, -1, 1)
        for i in 0..<min(8, hsl.count, o.hsl.count) {
            o.hsl[i].hue = clampD(o.hsl[i].hue + hsl[i].hue, -45, 45)
            o.hsl[i].sat = clampD(o.hsl[i].sat + hsl[i].sat, -1, 1)
            o.hsl[i].lum = clampD(o.hsl[i].lum + hsl[i].lum, -1, 1)
        }
        (o.shadowHue, o.shadowSat) = addHueSat(o.shadowHue, o.shadowSat, wheels.shadows.hue, wheels.shadows.sat)
        (o.midHue, o.midSat) = addHueSat(o.midHue, o.midSat, wheels.mids.hue, wheels.mids.sat)
        (o.highHue, o.highSat) = addHueSat(o.highHue, o.highSat, wheels.highs.hue, wheels.highs.sat)
        (o.globalHue, o.globalSat) = addHueSat(o.globalHue, o.globalSat, wheels.global.hue, wheels.global.sat)
        o.shadowLum = clampD(o.shadowLum + wheels.shadows.lum + wheels.global.lum, -1, 1)
        o.midLum = clampD(o.midLum + wheels.mids.lum + wheels.global.lum, -1, 1)
        o.highLum = clampD(o.highLum + wheels.highs.lum + wheels.global.lum, -1, 1)
        o.gradeBalance = clampD(o.gradeBalance + wheels.balance, -1, 1)
        o.skinHueShift += skinHue
        o.skinSat = clampD(o.skinSat + skinSat, -1, 1)
        o.skinLum = clampD(o.skinLum + skinLum, -1, 1)
        return o
    }

    /// The colour work of this photo, saved into a style (exposure, white balance, faces and crop stay with the photo).
    func bakedStyle(from l: LookSettings, name: String) -> LookSettings {
        var o = applied(to: l)
        o.curve = curve.after(l.curve)
        o.name = name
        return o
    }

    /// Keeps only what belongs to this photo alone (used after its colour work became a style).
    var withoutColourWork: FrameOffsets {
        var o = FrameOffsets()
        o.exposure = exposure; o.temperature = temperature; o.tint = tint; o.wbGains = wbGains
        o.faceLight = faceLight; o.skinSmooth = skinSmooth; o.crop = crop
        return o
    }

    /// Short Romanian name of what changed (for the undo menu).
    func changeLabel(from o: FrameOffsets) -> String {
        if temperature != o.temperature { return "Căldură" }
        if tint != o.tint { return "Tentă" }
        if wbGains != o.wbGains { return "Alb corect (pipetă)" }
        if exposure != o.exposure { return "Luminozitate" }
        if contrast != o.contrast { return "Contrast" }
        if highlights != o.highlights { return "Zone luminoase" }
        if shadows != o.shadows { return "Zone întunecate" }
        if vibrance != o.vibrance { return "Culori" }
        if faceLight != o.faceLight { return "Lumină pe fețe" }
        if skinSmooth != o.skinSmooth { return "Netezire piele" }
        if let i = (0..<8).first(where: { hsl[$0] != o.hsl[$0] }) { return "Culoare: \(hslBandNames[i])" }
        if wheels.shadows != o.wheels.shadows { return "Roată: umbre" }
        if wheels.mids != o.wheels.mids { return "Roată: tonuri medii" }
        if wheels.highs != o.wheels.highs { return "Roată: lumini" }
        if wheels.global != o.wheels.global { return "Roată: global" }
        if wheels.balance != o.wheels.balance { return "Echilibru roți" }
        if curve != o.curve { return "Curbă" }
        if skinHue != o.skinHue || skinSat != o.skinSat || skinLum != o.skinLum { return "Ton piele" }
        if crop != o.crop { return "Decupaj" }
        return "Editare"
    }
}

struct HistoryEntry {
    let label: String
    let offsets: FrameOffsets
    let date = Date()
}

// MARK: - Looks (one click)

struct LookPreset: Identifiable {
    let id = UUID()
    let look: LookSettings

    static let builtIn: [LookPreset] = {
        var warm = LookSettings.christmasModel
        warm.name = "Crăciun cald"; warm.keepWarmth = 0.55; warm.shadowSat = 0.15; warm.highHue = 65; warm.highSat = 0.2; warm.glow = 0.25
        var night = LookSettings.christmasModel
        night.name = "Noapte albastră"; night.keepWarmth = 0.2; night.shadowSat = 0.55; night.contrast = 0.22; night.vignette = 0.4
        var natural = LookSettings.neutral
        natural.name = "Natural"
        var bw = LookSettings.neutral
        bw.name = "Alb-negru"; bw.saturation = -1; bw.contrast = 0.2; bw.clarity = 0.25; bw.skinProtect = 0
        return [LookPreset(look: .christmasModel), LookPreset(look: warm), LookPreset(look: night), LookPreset(look: natural), LookPreset(look: bw)]
    }()
}

enum Straighten {
    /// Angle in degrees that levels the horizon, or nil when none is found.
    static func horizon(_ cg: CGImage) -> Double? {
        let r = VNDetectHorizonRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
        guard let a = r.results?.first?.angle else { return nil }
        return -Double(a) * 180 / .pi
    }
}
