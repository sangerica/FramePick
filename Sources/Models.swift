import Foundation
import CoreGraphics
import AppKit

// MARK: - Color spaces

enum InputColorSpace: String, Codable, CaseIterable, Identifiable {
    case rec709, srgb, rec2020, slog3, slog2
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rec709: return "Rec.709 (D65)"
        case .srgb: return "sRGB (D65)"
        case .rec2020: return "Rec.2020 SDR"
        case .slog3: return "Sony S-Log3 / S-Gamut3.Cine"
        case .slog2: return "Sony S-Log2 / S-Gamut"
        }
    }
}

enum OutputColorSpace: String, Codable, CaseIterable, Identifiable {
    case rec709, srgb, displayP3, adobeRGB, rec2020
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rec709: return "Rec.709 D65"
        case .srgb: return "sRGB D65"
        case .displayP3: return "Display P3"
        case .adobeRGB: return "Adobe RGB (1998)"
        case .rec2020: return "Rec.2020"
        }
    }
    var cgColorSpace: CGColorSpace {
        switch self {
        case .rec709: return CGColorSpace(name: CGColorSpace.itur_709)!
        case .srgb: return CGColorSpace(name: CGColorSpace.sRGB)!
        case .displayP3: return CGColorSpace(name: CGColorSpace.displayP3)!
        case .adobeRGB: return CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        case .rec2020: return CGColorSpace(name: CGColorSpace.itur_2020)!
        }
    }
}

// MARK: - Look (global grade)

struct HSLBand: Codable, Equatable {
    var hue: Double = 0      // degrees shift (-30...30)
    var sat: Double = 0      // -1...1
    var lum: Double = 0      // -1...1
}

let hslBandNames = ["Roșu", "Portocaliu", "Galben", "Verde", "Turcoaz", "Albastru", "Mov", "Magenta"]
// OkLCh hue centers (degrees)
let hslBandCenters: [Double] = [29, 65, 110, 142, 195, 255, 292, 328]

struct LookSettings: Codable, Equatable {
    var name: String = "Neutru"
    // Color management
    var input: InputColorSpace = .rec709
    var output: OutputColorSpace = .rec709

    // Auto
    var autoWB = true
    var keepWarmth: Double = 0.3          // 0 = fully neutral, 1 = keep original cast
    var autoExposure = true
    var autoBrightnessTarget: Double = 0.42
    var autoLevels = true
    var autoLevelsStrength: Double = 0.8
    var autoContrast = true
    var autoColor = false                 // per-channel levels
    var autoColorStrength: Double = 0.5
    var autoSkin = true
    var autoFaceExposure = true
    var faceTargetL: Double = 0.68

    // Basic
    var temperature: Double = 6500        // scene illuminant K (higher = warmer result)
    var tint: Double = 0                  // -100...100 (+ = magenta)
    var exposure: Double = 0              // EV
    var contrast: Double = 0              // -1...1
    var highlights: Double = 0            // -1...1
    var shadows: Double = 0               // -1...1
    var whites: Double = 0                // -1...1
    var blacks: Double = 0                // -1...1
    var vibrance: Double = 0              // -1...1
    var saturation: Double = 0            // -1...1

    // HSL
    var hsl: [HSLBand] = Array(repeating: HSLBand(), count: 8)

    // Color grading (OkLab hue degrees, sat 0...1)
    var shadowHue: Double = 240, shadowSat: Double = 0
    var midHue: Double = 60, midSat: Double = 0
    var highHue: Double = 60, highSat: Double = 0
    var shadowLum: Double = 0, midLum: Double = 0, highLum: Double = 0   // -1...1
    var globalHue: Double = 60, globalSat: Double = 0
    var gradeBalance: Double = 0          // -1...1
    var curve = ToneCurve()

    // Skin
    var skinTargetHue: Double = 55        // OkLCh hue of ideal skin
    var skinAlign: Double = 0.5           // pull skin towards target (0...1)
    var skinHueShift: Double = 0          // manual degrees
    var skinSat: Double = 0               // -1...1
    var skinLum: Double = 0               // -1...1
    var skinProtect: Double = 0.7         // protect skin from creative changes
    var skinWidth: Double = 28            // hue width of skin mask (deg)

    // Reference match
    var refStrength: Double = 0
    var refPaths: [String] = []

    // Detail & effects
    var noiseReduction: Double = 0        // 0...1
    var clarity: Double = 0               // -1...1
    var sharpen: Double = 0               // 0...1
    var glow: Double = 0                  // 0...1
    var glowThreshold: Double = 0.78
    var vignette: Double = 0              // 0...1

    static let neutral = LookSettings()

    static var christmasModel: LookSettings {
        var l = LookSettings()
        l.name = "Model Crăciun"
        l.keepWarmth = 0.3
        l.autoBrightnessTarget = 0.42
        l.contrast = 0.15
        l.highlights = -0.15
        l.shadows = 0.10
        l.blacks = -0.05
        l.vibrance = 0.12
        l.saturation = 0.04
        l.hsl[0] = HSLBand(hue: -6, sat: 0.15, lum: -0.04)
        l.hsl[2] = HSLBand(hue: -4, sat: -0.45, lum: 0)
        l.hsl[3] = HSLBand(hue: 10, sat: 0.10, lum: 0)
        l.hsl[5] = HSLBand(hue: -12, sat: 0, lum: 0)
        l.hsl[6] = HSLBand(hue: 0, sat: -0.5, lum: 0)
        l.hsl[7] = HSLBand(hue: 0, sat: -0.75, lum: 0)
        l.shadowHue = 240; l.shadowSat = 0.35
        l.highHue = 70; l.highSat = 0.10
        l.skinAlign = 0.5
        l.skinProtect = 0.7
        l.skinLum = 0.1
        l.refStrength = 0.3
        l.noiseReduction = 0.25
        l.clarity = 0.35
        l.sharpen = 0.4
        l.glow = 0.18
        l.glowThreshold = 0.78
        l.vignette = 0.3
        return l
    }
}

// Per-photo manual offsets
struct FrameOffsets: Codable, Equatable {
    // added on top of the global look; 0 = unchanged
    var exposure: Double = 0       // "Luminozitate", EV
    var temperature: Double = 0    // "Căldură", K delta
    var tint: Double = 0
    var wbGains: [Double]? = nil   // from the white-balance eyedropper; replaces automatic WB
    var contrast: Double = 0
    var highlights: Double = 0     // "Zone luminoase"
    var shadows: Double = 0        // "Zone întunecate"
    var vibrance: Double = 0       // "Culori"
    var faceLight: Double = 0      // extra EV on faces, 0...1
    var skinSmooth: Double = 0     // 0...1
    // advanced colour (all added on top of the style)
    var hsl: [HSLBand] = Array(repeating: HSLBand(), count: 8)
    var wheels = ColorWheels()
    var curve = ToneCurve()
    var skinHue: Double = 0        // degrees, - = more yellow, + = more pink
    var skinSat: Double = 0
    var skinLum: Double = 0
    var crop = CropSettings()

    var isZero: Bool { self == FrameOffsets() }
}

// Per-photo automatic measurements
struct ImageStats: Codable, Equatable {
    var wbGains: [Double] = [1, 1, 1]
    var ev: Double = 0
    var bp: Double = 0
    var wp: Double = 1
    var autoContrast: Double = 0
    var chanBP: [Double] = [0, 0, 0]
    var chanWP: [Double] = [1, 1, 1]
    var skinHue: Double? = nil
    var lab: [Double] = [0.5, 0.15, 0, 0.03, 0, 0.03]   // meanL, sdL, meanA, sdA, meanB, sdB
}

// MARK: - Analysis data

struct FrameMetrics: Codable {
    var times: [Double] = []
    var sharp: [Float] = []
    var motion: [Float] = []
    var luma: [Float] = []
    var stdev: [Float] = []
    var sig: [UInt8] = []          // 64 bytes per frame
    var fps: Double = 30
    var count: Int { times.count }

    func score(_ i: Int, motionWeight: Float, stats: ClipScoreStats) -> Float {
        let s = (log(max(sharp[i], 1e-3)) - stats.meanS) / max(stats.sdS, 1e-3)
        let m = (log(1 + motion[i]) - stats.meanM) / max(stats.sdM, 1e-3)
        return s - motionWeight * m
    }

    func scoreStats() -> ClipScoreStats {
        var st = ClipScoreStats()
        guard count > 1 else { return st }
        var sS: Float = 0, sS2: Float = 0, sM: Float = 0, sM2: Float = 0
        for i in 0..<count {
            let a = log(max(sharp[i], 1e-3)); let b = log(1 + motion[i])
            sS += a; sS2 += a * a; sM += b; sM2 += b * b
        }
        let n = Float(count)
        st.meanS = sS / n; st.sdS = sqrt(max(sS2 / n - st.meanS * st.meanS, 0))
        st.meanM = sM / n; st.sdM = sqrt(max(sM2 / n - st.meanM * st.meanM, 0))
        return st
    }

    func sigDistance(_ i: Int, _ j: Int) -> Float {
        var d = 0
        let a = i * 64, b = j * 64
        guard a + 64 <= sig.count, b + 64 <= sig.count else { return 255 }
        for k in 0..<64 { d += abs(Int(sig[a + k]) - Int(sig[b + k])) }
        return Float(d) / 64
    }

    func index(nearest t: Double) -> Int {
        guard !times.isEmpty else { return 0 }
        var lo = 0, hi = times.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] < t { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 && abs(times[lo - 1] - t) < abs(times[lo] - t) { return lo - 1 }
        return lo
    }
}

struct ClipScoreStats { var meanS: Float = 0, sdS: Float = 1, meanM: Float = 0, sdM: Float = 1 }

final class Clip: ObservableObject, Identifiable {
    let id: UUID
    let url: URL
    @Published var duration: Double = 0
    @Published var size: CGSize = .zero
    @Published var fps: Double = 30
    @Published var progress: Double = 0
    @Published var analyzing = false
    @Published var metrics: FrameMetrics? = nil
    @Published var error: String? = nil
    var scoreStats = ClipScoreStats()
    // preselection: only ticked clips, and only the chosen part of each, get analysed
    @Published var use = true
    @Published var rangeStart: Double = 0
    @Published var rangeEnd: Double = 0      // 0 = until the end

    var rangeEndValue: Double { rangeEnd > 0 ? min(rangeEnd, duration) : duration }
    var selectedDuration: Double { max(rangeEndValue - rangeStart, 0) }
    var isFullRange: Bool { rangeStart <= 0.001 && (rangeEnd <= 0 || rangeEnd >= duration - 0.001) }
    /// True when the analysed frames do not cover the chosen part yet.
    var needsAnalysis: Bool {
        guard let m = metrics, let a = m.times.first, let b = m.times.last else { return true }
        let tol = 1.5 / max(fps, 1)
        return rangeStart < a - tol || rangeEndValue > b + tol + 1 / max(fps, 1)
    }

    init(url: URL, id: UUID = UUID()) { self.url = url; self.id = id }
    var name: String { url.lastPathComponent }
}

final class SelectedFrame: ObservableObject, Identifiable {
    let id: UUID
    let clipID: UUID
    @Published var frameIndex: Int
    @Published var time: Double
    @Published var offsets = FrameOffsets()
    @Published var stats: ImageStats? = nil
    @Published var thumbnail: NSImage? = nil
    @Published var graded: NSImage? = nil
    @Published var included = true
    var history: [HistoryEntry] = []
    var historyIndex = -1
    var score: Float = 0

    init(clipID: UUID, frameIndex: Int, time: Double, id: UUID = UUID()) {
        self.id = id; self.clipID = clipID; self.frameIndex = frameIndex; self.time = time
    }
}

struct SelectionParams: Codable, Equatable {
    var count: Int = 50
    var minGap: Double = 2.0
    var diversity: Double = 0.5
    var minLuma: Double = 18
    var motionWeight: Double = 1.0
    var fairPerClip = true
    var durationExponent: Double = 0.6
}

// MARK: - Project persistence

struct ProjectFile: Codable {
    struct ClipEntry: Codable { var id: UUID; var path: String; var metrics: FrameMetrics?; var use: Bool? = nil; var rangeStart: Double? = nil; var rangeEnd: Double? = nil }
    struct FrameEntry: Codable { var id: UUID; var clipID: UUID; var frameIndex: Int; var time: Double; var offsets: FrameOffsets; var included: Bool; var score: Float? = nil }
    var version = 1
    var clips: [ClipEntry]
    var frames: [FrameEntry]
    var look: LookSettings
    var selection: SelectionParams
}

func timecode(_ t: Double, fps: Double) -> String {
    let f = max(fps.rounded(), 1)
    let total = Int((t * fps).rounded())
    let ff = total % Int(f)
    let s = (total / Int(f)) % 60
    let m = (total / Int(f) / 60) % 60
    let h = total / Int(f) / 3600
    return String(format: "%02d:%02d:%02d:%02d", h, m, s, ff)
}
