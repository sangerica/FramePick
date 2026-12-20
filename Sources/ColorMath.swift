import Foundation
import simd

typealias V3 = SIMD3<Double>

@inline(__always) func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
@inline(__always) func clampD(_ x: Double, _ a: Double, _ b: Double) -> Double { min(max(x, a), b) }
@inline(__always) func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t)
}
@inline(__always) func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

/// Signed angle difference a - b, in degrees, wrapped to -180...180.
@inline(__always) func angleDiff(_ a: Double, _ b: Double) -> Double {
    var d = (a - b).truncatingRemainder(dividingBy: 360)
    if d > 180 { d -= 360 }
    if d < -180 { d += 360 }
    return d
}

func mat3(_ r0: V3, _ r1: V3, _ r2: V3) -> simd_double3x3 { simd_double3x3(rows: [r0, r1, r2]) }

enum CM {
    // Rec.709 / sRGB primaries, D65
    static let rec709ToXYZ = mat3(V3(0.4124564, 0.3575761, 0.1804375),
                                  V3(0.2126729, 0.7151522, 0.0721750),
                                  V3(0.0193339, 0.1191920, 0.9503041))
    static let xyzToRec709 = rec709ToXYZ.inverse
    static let sgamut3cineToXYZ = mat3(V3(0.5990839208, 0.2489255161, 0.1024464902),
                                       V3(0.2150758201, 0.8850685017, -0.1001443219),
                                       V3(-0.0320658495, -0.0276583907, 1.1487819910))
    static let sgamutToXYZ = mat3(V3(0.7064827132, 0.1288010498, 0.1151721641),
                                  V3(0.2709796708, 0.7866064112, -0.0575860820),
                                  V3(-0.0096778454, 0.0046000375, 1.0941355587))
    static let rec2020ToXYZ = mat3(V3(0.6369580, 0.1446169, 0.1688810),
                                   V3(0.2627002, 0.6779981, 0.0593017),
                                   V3(0.0, 0.0280727, 1.0609851))
    static let sg3cTo709 = xyzToRec709 * sgamut3cineToXYZ
    static let sgTo709 = xyzToRec709 * sgamutToXYZ
    static let r2020To709 = xyzToRec709 * rec2020ToXYZ
    static let lumaW = V3(0.2126, 0.7152, 0.0722)

    // MARK: transfer functions
    @inline(__always) static func srgbEncode(_ x: Double) -> Double {
        let a = abs(x); let s: Double = x < 0 ? -1 : 1
        return s * (a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055)
    }
    @inline(__always) static func srgbDecode(_ x: Double) -> Double {
        let a = abs(x); let s: Double = x < 0 ? -1 : 1
        return s * (a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4))
    }
    @inline(__always) static func rec709Decode(_ v: Double) -> Double {
        let a = abs(v); let s: Double = v < 0 ? -1 : 1
        return s * (a < 0.081 ? a / 4.5 : pow((a + 0.099) / 1.099, 1 / 0.45))
    }
    @inline(__always) static func rec709Encode(_ l: Double) -> Double {
        let a = abs(l); let s: Double = l < 0 ? -1 : 1
        return s * (a < 0.018 ? 4.5 * a : 1.099 * pow(a, 0.45) - 0.099)
    }
    @inline(__always) static func slog3Decode(_ c: Double) -> Double {
        let x = c * 1023
        if x >= 171.2102946929 { return pow(10, (x - 420) / 261.5) * (0.18 + 0.01) - 0.01 }
        return (x - 95) * 0.01125 / (171.2102946929 - 95)
    }
    @inline(__always) static func slog2Decode(_ c: Double) -> Double {
        let y = (c - 64.0 / 1023.0) / (876.0 / 1023.0)
        let x = y >= 0.030001222851889303 ? pow(10, (y - 0.616596 - 0.03) / 0.432699) - 0.037584
                                          : (y - 0.030001222851889303) / 5.0
        return x * 0.9 * 219.0 / 155.0
    }
    @inline(__always) static func enc22(_ x: Double) -> Double { x < 0 ? -pow(-x, 1 / 2.2) : pow(x, 1 / 2.2) }
    @inline(__always) static func dec22(_ x: Double) -> Double { x < 0 ? -pow(-x, 2.2) : pow(x, 2.2) }

    /// Code values (0...1) → linear Rec.709/D65.
    @inline(__always) static func decode(_ c: V3, _ space: InputColorSpace) -> V3 {
        switch space {
        case .rec709: return V3(rec709Decode(c.x), rec709Decode(c.y), rec709Decode(c.z))
        case .srgb: return V3(srgbDecode(c.x), srgbDecode(c.y), srgbDecode(c.z))
        case .rec2020: return r2020To709 * V3(rec709Decode(c.x), rec709Decode(c.y), rec709Decode(c.z))
        case .slog3: return sg3cTo709 * V3(slog3Decode(c.x), slog3Decode(c.y), slog3Decode(c.z))
        case .slog2: return sgTo709 * V3(slog2Decode(c.x), slog2Decode(c.y), slog2Decode(c.z))
        }
    }

    // MARK: OkLab (linear sRGB/Rec.709 in)
    @inline(__always) static func oklab(_ c: V3) -> V3 {
        let l = 0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z
        let m = 0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z
        let s = 0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z
        let l_ = cbrt(l), m_ = cbrt(m), s_ = cbrt(s)
        return V3(0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
                  1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
                  0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_)
    }
    @inline(__always) static func oklabToLinear(_ lab: V3) -> V3 {
        let l_ = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
        let m_ = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
        let s_ = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        return V3(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                  -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                  -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    // MARK: white balance
    static func planckXY(_ T0: Double) -> (Double, Double) {
        let T = clampD(T0, 1667, 25000)
        let x: Double
        if T <= 4000 { x = -0.2661239e9 / (T * T * T) - 0.2343589e6 / (T * T) + 0.8776956e3 / T + 0.179910 }
        else { x = -3.0258469e9 / (T * T * T) + 2.1070379e6 / (T * T) + 0.2226347e3 / T + 0.240390 }
        let y: Double
        if T <= 2222 { y = -1.1063814 * x * x * x - 1.34811020 * x * x + 2.18555832 * x - 0.20219683 }
        else if T <= 4000 { y = -0.9549476 * x * x * x - 1.37418593 * x * x + 2.09137015 * x - 0.16748867 }
        else { y = 3.0817580 * x * x * x - 5.87338670 * x * x + 3.75112997 * x - 0.37001483 }
        return (x, y)
    }
    static func xyToXYZ(_ x: Double, _ y: Double) -> V3 { V3(x / y, 1, (1 - x - y) / y) }

    static let bradford = mat3(V3(0.8951, 0.2664, -0.1614), V3(-0.7502, 1.7135, 0.0367), V3(0.0389, -0.0685, 1.0296))

    static func cat(from src: V3, to dst: V3) -> simd_double3x3 {
        let s = bradford * src, d = bradford * dst
        let D = simd_double3x3(diagonal: V3(d.x / s.x, d.y / s.y, d.z / s.z))
        return bradford.inverse * D * bradford
    }

    /// Matrix in linear Rec.709 that treats the scene as lit by `kelvin` and adapts it to 6500K.
    /// Higher kelvin → warmer result (Lightroom semantics). tint > 0 → magenta.
    static func whiteBalanceMatrix(kelvin: Double, tint: Double) -> simd_double3x3 {
        let (sx, sy) = planckXY(kelvin)
        let (dx, dy) = planckXY(6500)
        let m = xyzToRec709 * cat(from: xyToXYZ(sx, sy), to: xyToXYZ(dx, dy)) * rec709ToXYZ
        let g = pow(2.0, -tint * 0.003)
        let tintM = simd_double3x3(diagonal: V3(1, g, 1))
        // keep luminance of white constant
        var r = tintM * m
        let w = r * V3(1, 1, 1)
        let lum = simd_dot(lumaW, w)
        if lum > 0 { r = r * (1 / lum) }
        return r
    }

    /// Soft gamut map toward luminance so nothing is negative and nothing exceeds 1.
    @inline(__always) static func gamutMap(_ c: V3) -> V3 {
        var v = c
        let y = max(simd_dot(lumaW, v), 0)
        let mn = min(v.x, min(v.y, v.z))
        if mn < 0 { let t = y / max(y - mn, 1e-9); v = V3(repeating: y) + (v - V3(repeating: y)) * t }
        let mx = max(v.x, max(v.y, v.z))
        if mx > 1 && y < 1 { let t = (1 - y) / max(mx - y, 1e-9); v = V3(repeating: y) + (v - V3(repeating: y)) * t }
        return simd_clamp(v, V3(repeating: 0), V3(repeating: 1))
    }
}
