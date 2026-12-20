import Foundation
import simd
import CoreGraphics

struct RefStats: Equatable, Codable { var mean: V3; var sd: V3 }

/// Per-photo colour transform. Built from the global look, the photo's automatic stats and its manual offsets.
/// Input: code values 0...1 (as stored in the file). Output: sRGB-encoded values 0...1.
struct ColorPipeline {
    let look: LookSettings        // effective look (global + this photo)
    let baseLook: LookSettings
    let offsets: FrameOffsets
    let curveStyle: CurveTables?    // the style's curve
    let curvePhoto: CurveTables?    // then this photo's own curve
    let globalVec: V3
    let stats: ImageStats
    let ref: RefStats?
    let gains: V3
    let wb: simd_double3x3
    let expMul: Double
    let bp: Double, wp: Double
    let contrastG: Double
    let cbp: V3, cwp: V3
    let skinDelta: Double
    let skinCenter: Double
    let gradeVec: (V3, V3, V3)   // (a,b,0) offsets for shadows, mids, highs

    init(look look0: LookSettings, stats: ImageStats, offsets: FrameOffsets = FrameOffsets(), ref: RefStats?) {
        let look = offsets.applied(to: look0)
        self.look = look
        baseLook = look0
        self.offsets = offsets
        curveStyle = look0.curve.isIdentity ? nil : CurveTables(look0.curve)
        curvePhoto = offsets.curve.isIdentity ? nil : CurveTables(offsets.curve)
        self.stats = stats
        self.ref = ref
        let g: V3
        if let p = offsets.wbGains, p.count == 3 { g = V3(p[0], p[1], p[2]) }
        else { g = look.autoWB ? V3(stats.wbGains[0], stats.wbGains[1], stats.wbGains[2]) : V3(1, 1, 1) }
        gains = g
        wb = CM.whiteBalanceMatrix(kelvin: look.temperature + offsets.temperature, tint: look.tint + offsets.tint)
        let ev = (look.autoExposure ? stats.ev : 0) + look.exposure + offsets.exposure
        expMul = pow(2, ev)
        if look.autoLevels {
            bp = stats.bp * look.autoLevelsStrength
            wp = 1 - (1 - stats.wp) * look.autoLevelsStrength
        } else { bp = 0; wp = 1 }
        let c = look.contrast + (look.autoContrast ? stats.autoContrast : 0)
        contrastG = c >= 0 ? 1 + 1.5 * c : 1 / (1 + 1.5 * abs(c))
        if look.autoColor {
            let s = look.autoColorStrength
            cbp = V3(stats.chanBP[0], stats.chanBP[1], stats.chanBP[2]) * s
            cwp = V3(repeating: 1) - (V3(repeating: 1) - V3(stats.chanWP[0], stats.chanWP[1], stats.chanWP[2])) * s
        } else { cbp = V3(repeating: 0); cwp = V3(repeating: 1) }
        var sd = look.skinHueShift
        if look.autoSkin, let sh = stats.skinHue { sd += angleDiff(look.skinTargetHue, sh) * look.skinAlign }
        skinDelta = sd
        skinCenter = (look.autoSkin ? stats.skinHue : nil) ?? look.skinTargetHue
        func v(_ hue: Double, _ sat: Double) -> V3 {
            let r = hue * .pi / 180; return V3(cos(r), sin(r), 0) * (sat * 0.05)
        }
        gradeVec = (v(look.shadowHue, look.shadowSat), v(look.midHue, look.midSat), v(look.highHue, look.highSat))
        globalVec = v(look.globalHue, look.globalSat)
    }

    // MARK: stages

    @inline(__always) func linearStage(_ c: V3) -> V3 {
        var l = CM.decode(c, look.input)
        l = l * gains
        l = wb * l
        return l * expMul
    }

    @inline(__always) func tone(_ x0: Double) -> Double {
        var x = (x0 - bp) / max(wp - bp, 0.05)
        let xc = clamp01(x)
        let om = 1 - xc
        x += look.blacks * 0.15 * om * om * om * om
        x += look.whites * 0.15 * xc * xc * xc * xc
        x += look.shadows * 0.18 * 6.75 * xc * om * om
        x += look.highlights * 0.18 * 6.75 * xc * xc * om
        let p = 0.46, g = contrastG
        if x > 0 && x < 1 {
            if x < p { x = p * pow(x / p, g) } else { x = 1 - (1 - p) * pow((1 - x) / (1 - p), g) }
        }
        if x > 0.9 { x = 0.9 + 0.1 * tanh((x - 0.9) / 0.1) }
        return max(x, 0)
    }

    @inline(__always) func toneStage(_ l: V3) -> V3 {
        var e = V3(CM.enc22(l.x), CM.enc22(l.y), CM.enc22(l.z))
        if look.autoColor {
            e = (e - cbp) / simd_max(cwp - cbp, V3(repeating: 0.05))
        }
        e = V3(tone(e.x), tone(e.y), tone(e.z))
        if let c = curveStyle { e = c.apply(e) }
        if let c = curvePhoto { e = c.apply(e) }
        return V3(CM.dec22(e.x), CM.dec22(e.y), CM.dec22(e.z))
    }

    @inline(__always) func skinWeight(_ L: Double, _ C: Double, _ h: Double) -> Double {
        let d = abs(angleDiff(h, skinCenter))
        let w = look.skinWidth
        let wh = 1 - smoothstep(w * 0.5, w, d)
        if wh <= 0 { return 0 }
        let wc = smoothstep(0.018, 0.04, C) * (1 - smoothstep(0.17, 0.24, C))
        let wl = smoothstep(0.2, 0.35, L) * (1 - smoothstep(0.93, 0.99, L))
        return wh * wc * wl
    }

    @inline(__always) func bandWeights(_ h: Double, _ out: inout (Double, Double, Double)) {
        // piecewise-linear interpolation of band settings between neighbouring centres (sum of weights = 1)
        let c = hslBandCenters
        let n = c.count
        var i = n - 1
        for k in 0..<n where h >= c[k] { i = k }
        if h < c[0] { i = n - 1 }
        let j = (i + 1) % n
        var span = c[j] - c[i]; if span <= 0 { span += 360 }
        var d = h - c[i]; if d < 0 { d += 360 }
        let t = clamp01(d / span)
        let a = look.hsl[i], b = look.hsl[j]
        out = (lerp(a.hue, b.hue, t), lerp(a.sat, b.sat, t), lerp(a.lum, b.lum, t))
    }

    /// Up to (and including) creative OkLab adjustments; returns OkLab before reference match.
    @inline(__always) func labStage(_ lin: V3) -> (V3, Double) {
        let lab = CM.oklab(lin)
        var L = lab.x
        var C = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        var h = atan2(lab.z, lab.y) * 180 / .pi
        if h < 0 { h += 360 }
        let ws = skinWeight(L, C, h)
        if ws > 0 {
            h += ws * skinDelta
            C *= max(0, 1 + ws * look.skinSat)
            L += ws * look.skinLum * 0.08
        }
        let protect = 1 - look.skinProtect * ws
        let cr = smoothstep(0.01, 0.06, C)
        var b: (Double, Double, Double) = (0, 0, 0)
        bandWeights(h, &b)
        h += b.0 * protect * cr
        C *= max(0, 1 + b.1 * protect * cr)
        L += b.2 * 0.12 * cr * protect
        C *= max(0, 1 + look.vibrance * (1 - min(C / 0.2, 1)) * (1 - 0.5 * look.skinProtect * ws))
        C *= max(0, 1 + look.saturation * (1 - 0.3 * look.skinProtect * ws))
        let hr = h * .pi / 180
        var a2 = C * cos(hr), b2 = C * sin(hr)
        let bal = look.gradeBalance
        let wS = 1 - smoothstep(0.0, 0.5 + 0.2 * bal, L)
        let wH = smoothstep(0.45 + 0.2 * bal, 1.0, L)
        let wM = max(0, 1 - wS - wH)
        let gp = 1 - 0.6 * look.skinProtect * ws
        a2 += (gradeVec.0.x * wS + gradeVec.1.x * wM + gradeVec.2.x * wH) * gp
        b2 += (gradeVec.0.y * wS + gradeVec.1.y * wM + gradeVec.2.y * wH) * gp
        a2 += globalVec.x * gp; b2 += globalVec.y * gp
        let lumShift = (look.shadowLum * wS + look.midLum * wM + look.highLum * wH) * 0.1
        if lumShift != 0 { L = max(0, L + lumShift * (1 - 0.5 * look.skinProtect * ws)) }
        return (V3(L, a2, b2), ws)
    }

    @inline(__always) func refStage(_ lab: V3, _ ws: Double) -> V3 {
        guard let r = ref, look.refStrength > 0, stats.lab.count == 6 else { return lab }
        let m = V3(stats.lab[0], stats.lab[2], stats.lab[4])
        let s = V3(max(stats.lab[1], 0.01), max(stats.lab[3], 0.005), max(stats.lab[5], 0.005))
        var ratio = r.sd / s
        ratio = simd_clamp(ratio, V3(0.6, 0.5, 0.5), V3(1.6, 1.8, 1.8))
        let t = (lab - m) * ratio + r.mean
        let k = look.refStrength * (1 - 0.7 * look.skinProtect * ws)
        return lab + (t - lab) * k
    }

    /// Full transform: code values → sRGB-encoded output.
    @inline(__always) func process(_ c: V3) -> V3 {
        let lin = toneStage(linearStage(c))
        var (lab, ws) = labStage(lin)
        lab = refStage(lab, ws)
        let out = CM.gamutMap(CM.oklabToLinear(lab))
        return V3(CM.srgbEncode(out.x), CM.srgbEncode(out.y), CM.srgbEncode(out.z))
    }

    /// Same photo, brighter by `ev` (used through the face mask).
    func brighter(_ ev: Double) -> ColorPipeline {
        var o = offsets; o.exposure += ev
        return ColorPipeline(look: baseLook, stats: stats, offsets: o, ref: ref)
    }

    func labBeforeRef(_ c: V3) -> V3 { labStage(toneStage(linearStage(c))).0 }

    /// RGBA Float32 colour cube (r fastest) for CIColorCubeWithColorSpace (sRGB).
    func cube(size n: Int) -> Data {
        var data = [Float](repeating: 1, count: n * n * n * 4)
        let inv = 1.0 / Double(n - 1)
        data.withUnsafeMutableBufferPointer { b0 in
            let buf = b0.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                var i = b * n * n * 4
                for g in 0..<n {
                    for r in 0..<n {
                        let o = process(V3(Double(r) * inv, Double(g) * inv, Double(b) * inv))
                        buf[i] = Float(o.x); buf[i + 1] = Float(o.y); buf[i + 2] = Float(o.z); buf[i + 3] = 1
                        i += 4
                    }
                }
            }
        }
        return data.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

// MARK: - Pixel access

struct PixelBuffer {
    var w: Int, h: Int
    var data: [UInt8]   // RGBA8, code values (no colour conversion)
    @inline(__always) func rgb(_ i: Int) -> V3 {
        let o = i * 4
        return V3(Double(data[o]), Double(data[o + 1]), Double(data[o + 2])) / 255
    }
}

extension CGImage {
    /// Draw into an RGBA8 buffer using the image's own colour space, so pixel values stay identical (no conversion).
    func pixels(maxSide: Int) -> PixelBuffer? {
        let s = min(1.0, Double(maxSide) / Double(max(width, height)))
        let w = max(1, Int(Double(width) * s)), h = max(1, Int(Double(height) * s))
        let cs = (colorSpace?.model == .rgb ? colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = data.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? PixelBuffer(w: w, h: h, data: data) : nil
    }

    /// Same pixels, reinterpreted as sRGB-encoded (identity: values unchanged).
    var asCodeValues: CGImage {
        copy(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? self
    }
}

// MARK: - Automatic measurements

enum AutoAnalysis {
    static func percentile(_ v: inout [Double], _ p: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let k = Int(clampD(p, 0, 1) * Double(v.count - 1))
        // partial selection is enough but full sort of a few thousand values is cheap
        return v[k]
    }

    /// faces: rectangles in pixel coordinates of `px` (top-left origin).
    static func measure(_ px: PixelBuffer, faces: [CGRect], look: LookSettings) -> ImageStats {
        var st = ImageStats()
        let n = px.w * px.h
        guard n > 0 else { return st }
        var lin = [V3](repeating: .zero, count: n)
        var lum = [Double](repeating: 0, count: n)
        var clipped = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let c = px.rgb(i)
            clipped[i] = max(c.x, max(c.y, c.z)) > 0.97
            let l = CM.decode(c, look.input)
            lin[i] = l
            lum[i] = simd_dot(CM.lumaW, l)
        }
        // --- white balance: white patch (bright, unclipped) + grey world
        var sortedL = lum.sorted()
        let pTop = percentile(&sortedL, 0.975)
        let pLo = percentile(&sortedL, 0.05), pHi = percentile(&sortedL, 0.95)
        var wpSum = V3.zero, wpN = 0.0, gwSum = V3.zero, gwN = 0.0
        for i in 0..<n {
            if !clipped[i] && lum[i] >= pTop { wpSum += lin[i]; wpN += 1 }
            if lum[i] >= pLo && lum[i] <= pHi { gwSum += lin[i]; gwN += 1 }
        }
        func gainsFrom(_ s: V3) -> V3 {
            let a = simd_max(s, V3(repeating: 1e-6))
            return V3(a.y / a.x, 1, a.y / a.z)
        }
        var g = V3(1, 1, 1)
        if wpN > 10 && gwN > 10 {
            let a = gainsFrom(wpSum / wpN), b = gainsFrom(gwSum / gwN)
            g = V3(exp(0.65 * log(a.x) + 0.35 * log(b.x)), 1, exp(0.65 * log(a.z) + 0.35 * log(b.z)))
        } else if gwN > 10 { g = gainsFrom(gwSum / gwN) }
        g = simd_clamp(g, V3(repeating: 0.5), V3(repeating: 2.0))
        let k = 1 - look.keepWarmth
        g = V3(pow(g.x, k), 1, pow(g.z, k))
        // normalise so luminance of grey stays the same
        g = g / simd_dot(CM.lumaW, g)
        st.wbGains = [g.x, g.y, g.z]

        // --- exposure
        var e = [Double](repeating: 0, count: n)
        var ylin = [Double](repeating: 0, count: n)
        for i in 0..<n { let y = max(simd_dot(CM.lumaW, lin[i] * g), 0); ylin[i] = y; e[i] = pow(y, 1 / 2.2) }
        var es = e.sorted()
        let lo = Int(Double(n) * 0.02), hi = max(lo + 1, Int(Double(n) * 0.98))
        let mean = es[lo..<hi].reduce(0, +) / Double(hi - lo)
        let p97 = percentile(&es, 0.97)
        var ev = 2.2 * log2(look.autoBrightnessTarget / max(mean, 0.01))
        if p97 > 0.01 { ev = min(ev, 2.2 * log2(1.0 / p97) + 0.6) }
        // faces
        var faceY = 0.0, faceN = 0.0
        var skinH: [Double] = [], skinW: [Double] = []
        for r in faces {
            let x0 = Int(r.minX + r.width * 0.25), x1 = Int(r.maxX - r.width * 0.25)
            let y0 = Int(r.minY + r.height * 0.3), y1 = Int(r.maxY - r.height * 0.15)
            guard x1 > x0, y1 > y0 else { continue }
            for y in max(0, y0)..<min(px.h, y1) {
                for x in max(0, x0)..<min(px.w, x1) {
                    let i = y * px.w + x
                    faceY += ylin[i]; faceN += 1
                }
            }
        }
        if look.autoFaceExposure && faceN > 20 {
            let fy = faceY / faceN
            let target = pow(look.faceTargetL, 3)  // OkLab L ≈ cbrt(Y)
            let evFace = log2(target / max(fy, 1e-4))
            ev = 0.4 * ev + 0.6 * evFace
        }
        ev = clampD(ev, -2.0, 2.5)
        st.ev = ev
        let mul = pow(2, ev)

        // --- levels on exposed image (encoded domain)
        var el = e.map { $0 * pow(mul, 1 / 2.2) }
        el.sort()
        st.bp = min(percentile(&el, 0.003), 0.15)
        st.wp = clampD(percentile(&el, 0.997), 0.75, 1.0)
        // auto contrast from spread of levelled luminance
        var s1 = 0.0, s2 = 0.0
        for v in el { let x = clamp01((v - st.bp) / max(st.wp - st.bp, 0.05)); s1 += x; s2 += x * x }
        let sd = (s2 / Double(n) - pow(s1 / Double(n), 2)).squareRoot()
        st.autoContrast = clampD((0.21 - sd) * 1.5, -0.15, 0.35)
        // per-channel levels
        var cr = [Double](), cg = [Double](), cb = [Double]()
        cr.reserveCapacity(n); cg.reserveCapacity(n); cb.reserveCapacity(n)
        for i in 0..<n {
            let v = lin[i] * g * mul
            cr.append(CM.enc22(v.x)); cg.append(CM.enc22(v.y)); cb.append(CM.enc22(v.z))
        }
        cr.sort(); cg.sort(); cb.sort()
        st.chanBP = [min(percentile(&cr, 0.005), 0.2), min(percentile(&cg, 0.005), 0.2), min(percentile(&cb, 0.005), 0.2)]
        st.chanWP = [max(percentile(&cr, 0.995), 0.6), max(percentile(&cg, 0.995), 0.6), max(percentile(&cb, 0.995), 0.6)]

        // --- skin hue
        func addSkin(_ i: Int, faceMode: Bool) {
            let lab = CM.oklab(lin[i] * g * mul)
            let C = (lab.y * lab.y + lab.z * lab.z).squareRoot()
            var h = atan2(lab.z, lab.y) * 180 / .pi; if h < 0 { h += 360 }
            let okH = faceMode ? (h > 0 && h < 110) : (h > 25 && h < 90)
            let okC = faceMode ? (C > 0.02 && C < 0.2) : (C > 0.04 && C < 0.15)
            let okL = faceMode ? (lab.x > 0.25 && lab.x < 0.95) : (lab.x > 0.4 && lab.x < 0.88)
            if okH && okC && okL { skinH.append(h); skinW.append(C) }
        }
        for r in faces {
            let x0 = Int(r.minX + r.width * 0.25), x1 = Int(r.maxX - r.width * 0.25)
            let y0 = Int(r.minY + r.height * 0.3), y1 = Int(r.maxY - r.height * 0.15)
            guard x1 > x0, y1 > y0 else { continue }
            for y in max(0, y0)..<min(px.h, y1) { for x in max(0, x0)..<min(px.w, x1) { addSkin(y * px.w + x, faceMode: true) } }
        }
        if skinH.count < 15 {
            skinH.removeAll(); skinW.removeAll()
            for i in Swift.stride(from: 0, to: n, by: 2) { addSkin(i, faceMode: false) }
            if Double(skinH.count) < Double(n / 2) * 0.005 { skinH.removeAll() }
        }
        if !skinH.isEmpty {
            var sx = 0.0, sy = 0.0
            for (h, w) in zip(skinH, skinW) { sx += cos(h * .pi / 180) * w; sy += sin(h * .pi / 180) * w }
            var h = atan2(sy, sx) * 180 / .pi; if h < 0 { h += 360 }
            st.skinHue = h
        }
        return st
    }

    /// OkLab mean/sd of the photo as graded *without* reference matching.
    static func labStats(_ px: PixelBuffer, pipeline: ColorPipeline) -> [Double] {
        var s = V3.zero, s2 = V3.zero
        var cnt = 0.0
        let n = px.w * px.h
        for i in Swift.stride(from: 0, to: n, by: 2) {
            let lab = pipeline.labBeforeRef(px.rgb(i))
            s += lab; s2 += lab * lab; cnt += 1
        }
        let m = s / cnt
        let sd = simd_max(s2 / cnt - m * m, V3.zero).squareRoot()
        return [m.x, sd.x, m.y, sd.y, m.z, sd.z]
    }

    /// Reference images are display-referred sRGB.
    static func refStats(_ images: [CGImage]) -> RefStats? {
        var s = V3.zero, s2 = V3.zero, cnt = 0.0
        for img in images {
            guard let px = img.pixels(maxSide: 320) else { continue }
            for i in 0..<(px.w * px.h) {
                let c = px.rgb(i)
                let lab = CM.oklab(V3(CM.srgbDecode(c.x), CM.srgbDecode(c.y), CM.srgbDecode(c.z)))
                s += lab; s2 += lab * lab; cnt += 1
            }
        }
        guard cnt > 0 else { return nil }
        let m = s / cnt
        return RefStats(mean: m, sd: simd_max(s2 / cnt - m * m, V3.zero).squareRoot())
    }
}
