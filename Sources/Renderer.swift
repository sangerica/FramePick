import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

enum ExportFormat: String, Codable, CaseIterable, Identifiable {
    case jpeg, heic, png, tiff
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var ext: String { self == .jpeg ? "jpg" : rawValue }
    var utType: UTType { switch self { case .jpeg: return .jpeg; case .heic: return .heic; case .png: return .png; case .tiff: return .tiff } }
    var supports16: Bool { self == .png || self == .tiff }
    var lossy: Bool { self == .jpeg || self == .heic }
}

enum SizeMode: String, Codable, CaseIterable, Identifiable {
    case original, longEdge, scale
    var id: String { rawValue }
    var label: String { switch self { case .original: return "Original"; case .longEdge: return "Latura lungă (px)"; case .scale: return "Procent" } }
}

enum UpscaleMode: String, Codable, CaseIterable, Identifiable {
    case none, lanczos, ai
    var id: String { rawValue }
    var label: String { switch self { case .none: return "Fără"; case .lanczos: return "Lanczos + detaliu (rapid)"; case .ai: return "AI Real-ESRGAN (lent, calitate)" } }
}

enum CropAspect: String, Codable, CaseIterable, Identifiable {
    case original, a3x2, a2x3, a4x5, a5x4, a1x1, a16x9, a9x16
    var id: String { rawValue }
    var label: String {
        switch self {
        case .original: return "Original"; case .a3x2: return "3:2"; case .a2x3: return "2:3"; case .a4x5: return "4:5"
        case .a5x4: return "5:4"; case .a1x1: return "1:1"; case .a16x9: return "16:9"; case .a9x16: return "9:16"
        }
    }
    var ratio: Double? {
        switch self {
        case .original: return nil; case .a3x2: return 1.5; case .a2x3: return 2.0 / 3; case .a4x5: return 0.8
        case .a5x4: return 1.25; case .a1x1: return 1; case .a16x9: return 16.0 / 9; case .a9x16: return 9.0 / 16
        }
    }
}

struct ExportPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var enabled = true
    var format: ExportFormat = .jpeg
    var quality: Double = 0.95
    var bitDepth = 8
    var colorSpace: OutputColorSpace = .rec709
    var sizeMode: SizeMode = .original
    var longEdge = 3840
    var scalePct: Double = 100
    var upscale: UpscaleMode = .none
    var aiInput = 1280
    var aiTexture: Double = 0.18
    var aiModel = "realesrgan-x4plus"
    var crop: CropAspect = .original
    var subfolder = ""
    var naming = "{proiect}_{nr}"
    var outputSharpen: Double = 0
    var embedMetadata = true

    static var defaults: [ExportPreset] {
        var a = ExportPreset(name: "Client JPEG – rezoluție originală"); a.subfolder = "JPEG"
        var b = ExportPreset(name: "Web JPEG 2048 px"); b.enabled = false; b.sizeMode = .longEdge; b.longEdge = 2048
        b.quality = 0.88; b.colorSpace = .srgb; b.subfolder = "Web"; b.outputSharpen = 0.25
        var c = ExportPreset(name: "Print TIFF 16-bit Adobe RGB"); c.enabled = false; c.format = .tiff; c.bitDepth = 16
        c.colorSpace = .adobeRGB; c.subfolder = "Print TIFF"
        var d = ExportPreset(name: "Instagram 4:5 – 1080×1350"); d.enabled = false; d.crop = .a4x5; d.sizeMode = .longEdge
        d.longEdge = 1350; d.colorSpace = .srgb; d.subfolder = "Instagram"; d.outputSharpen = 0.3; d.quality = 0.9
        var e = ExportPreset(name: "Superscale AI 4K JPEG"); e.enabled = false; e.upscale = .ai; e.subfolder = "Superscale AI"
        var f = ExportPreset(name: "Superscale AI 8K TIFF 16-bit"); f.enabled = false; f.upscale = .ai; f.format = .tiff
        f.bitDepth = 16; f.sizeMode = .scale; f.scalePct = 200; f.aiInput = 1920; f.subfolder = "8K"
        var g = ExportPreset(name: "PNG 16-bit Display P3"); g.enabled = false; g.format = .png; g.bitDepth = 16
        g.colorSpace = .displayP3; g.subfolder = "PNG"
        var h = ExportPreset(name: "HEIC Display P3"); h.enabled = false; h.format = .heic; h.colorSpace = .displayP3
        h.quality = 0.9; h.subfolder = "HEIC"
        return [a, b, c, d, e, f, g, h]
    }
}

final class Renderer {
    static let shared = Renderer()
    let ctx: CIContext
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    init() {
        ctx = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ])
    }

    func source(_ cg: CGImage) -> CIImage { CIImage(cgImage: cg.asCodeValues) }

    /// Apply the grade (noise reduction → colour cube → clarity → sharpen → glow → vignette).
    func grade(_ input: CIImage, pipeline: ColorPipeline, cubeSize: Int, extraSharpen: Double = 0, faces: [CGRect]? = nil) -> CIImage {
        let look = pipeline.look
        let ext = input.extent
        let base = Double(ext.width) / 3840.0
        var img = input
        if look.noiseReduction > 0 {
            img = img.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.004 + 0.04 * look.noiseReduction,
                "inputSharpness": 0.5,
            ])
        }
        let pre = img
        img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": cubeSize,
            "inputCubeData": pipeline.cube(size: cubeSize),
            "inputColorSpace": srgb,
        ])
        if let faces, !faces.isEmpty {
            img = applyFaces(faces, base: img, pre: pre, pipeline: pipeline, scale: base)
        }
        if look.clarity != 0 {
            img = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                "inputRadius": max(2, 36 * base), "inputIntensity": look.clarity * 0.5,
            ]).cropped(to: ext)
        }
        let sh = look.sharpen + extraSharpen
        if sh > 0 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": sh * 0.9, "inputRadius": max(0.6, 1.8 * base),
            ])
        }
        if look.glow > 0 {
            let t = pow(look.glowThreshold, 2.2)
            let k = 1 / max(1 - t, 0.01)
            let thr = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: -t * k, y: -t * k, z: -t * k, w: 0),
            ]).applyingFilter("CIColorClamp")
            let blurred = thr.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(3, 45 * base)]).cropped(to: ext)
            let g = look.glow * 1.6
            let scaled = blurred.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: g, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
            img = scaled.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        }
        if look.vignette > 0 {
            img = img.applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: ext.midX, y: ext.midY),
                kCIInputRadiusKey: max(ext.width, ext.height) * 0.55,
                kCIInputIntensityKey: look.vignette,
                "inputFalloff": 0.6,
            ])
        }
        return img.cropped(to: ext)
    }

    /// "Lumină pe fețe" and "Netezire piele": a brighter / softer version blended in through soft ellipses over the faces.
    func applyFaces(_ faces: [CGRect], base: CIImage, pre: CIImage, pipeline: ColorPipeline, scale: Double) -> CIImage {
        let o = pipeline.offsets
        guard o.faceLight > 0 || o.skinSmooth > 0 else { return base }
        let ext = base.extent
        var adj = base
        if o.faceLight > 0 {
            adj = pre.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": 33, "inputCubeData": pipeline.brighter(o.faceLight * 0.6).cube(size: 33), "inputColorSpace": srgb,
            ])
        }
        if o.skinSmooth > 0 {
            let blur = adj.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(1.5, 7 * scale)]).cropped(to: ext)
            adj = blur.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: adj, kCIInputTimeKey: 1 - 0.7 * o.skinSmooth]).cropped(to: ext)
        }
        let mask = FaceMask.image(faces: faces, ext: ext)
        return adj.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask]).cropped(to: ext)
    }

    /// Straighten and crop. Output starts at (0,0).
    func geometry(_ input: CIImage, crop c: CropSettings) -> CIImage {
        if c.isIdentity { return input }
        var img = input.transformed(by: CGAffineTransform(translationX: -input.extent.minX, y: -input.extent.minY))
        let full = img.extent
        if c.angle != 0 {
            let t = CGAffineTransform(translationX: full.midX, y: full.midY)
                .rotated(by: CGFloat(c.angle * .pi / 180)).translatedBy(x: -full.midX, y: -full.midY)
            img = img.clampedToExtent().transformed(by: t).cropped(to: full)
        }
        let r = c.rect
        let cr = CGRect(x: full.minX + r.minX * full.width, y: full.minY + (1 - r.maxY) * full.height,
                        width: r.width * full.width, height: r.height * full.height).integral.intersection(full)
        img = img.cropped(to: cr)
        return img.transformed(by: CGAffineTransform(translationX: -cr.minX, y: -cr.minY))
    }

    /// Face rectangles of the image being rendered; detected only when a face slider is used.
    private let faceCache = NSCache<NSString, FacesBox>()
    final class FacesBox { let v: [CGRect]; init(_ v: [CGRect]) { self.v = v } }

    func faces(_ img: CIImage, pipeline: ColorPipeline, key: String?) -> [CGRect]? {
        let o = pipeline.offsets
        guard o.faceLight > 0 || o.skinSmooth > 0 else { return nil }
        let k = key.map { $0 as NSString }
        if let k, let hit = faceCache.object(forKey: k) { return hit.v }
        let v = FaceMask.detect(img)
        if let k { faceCache.setObject(FacesBox(v), forKey: k) }
        return v
    }

    func scaled(_ img: CIImage, to width: Double) -> CIImage {
        let s = width / Double(img.extent.width)
        if abs(s - 1) < 0.001 { return img }
        let r = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1.0])
        return r.transformed(by: CGAffineTransform(translationX: -r.extent.minX, y: -r.extent.minY))
    }

    /// `faceKey` identifies the frame, so face detection runs once per photo instead of on every slider move.
    func preview(_ cg: CGImage, pipeline: ColorPipeline, maxSide: Int, graded: Bool = true, applyCrop: Bool = true,
                 faceKey: String? = nil) -> CGImage? {
        var img = source(cg)
        if applyCrop { img = geometry(img, crop: pipeline.offsets.crop) }
        let side = Double(max(img.extent.width, img.extent.height))
        if side > Double(maxSide) { img = scaled(img, to: Double(img.extent.width) * Double(maxSide) / side) }
        if graded {
            let key = faceKey.map { "\($0)-\(applyCrop ? pipeline.offsets.crop.key : "full")" }
            img = grade(img, pipeline: pipeline, cubeSize: 33, faces: faces(img, pipeline: pipeline, key: key))
        }
        return ctx.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: srgb)
    }

    // MARK: export

    struct ExportJob {
        var source: CGImage
        var pipeline: ColorPipeline
        var preset: ExportPreset
        var url: URL
        var description: String
    }

    func targetWidth(srcW: Double, srcH: Double, preset: ExportPreset, cropRatio: Double) -> Double {
        // dimensions after crop at source scale
        var cw = srcW, ch = srcH
        if cropRatio > srcW / srcH { ch = srcW / cropRatio } else { cw = srcH * cropRatio }
        switch preset.sizeMode {
        case .original: return cw
        case .scale: return cw * preset.scalePct / 100
        case .longEdge: return cw >= ch ? Double(preset.longEdge) : Double(preset.longEdge) * cw / ch
        }
    }

    func export(_ job: ExportJob) throws {
        let p = job.preset
        var src = job.source
        if !job.pipeline.offsets.crop.isIdentity {
            let g = geometry(source(job.source), crop: job.pipeline.offsets.crop)
            guard let c = ctx.createCGImage(g, from: g.extent, format: .RGBA16, colorSpace: srgb) else { throw AnalysisError(message: "Decupajul a eșuat") }
            src = c
        }
        let srcW = Double(src.width), srcH = Double(src.height)
        let ratio = p.crop.ratio ?? srcW / srcH
        let outW = targetWidth(srcW: srcW, srcH: srcH, preset: p, cropRatio: ratio)
        // full-frame width needed so that after cropping we get outW
        var cropW = srcW
        if ratio < srcW / srcH { cropW = srcH * ratio }
        let fullW = outW * srcW / cropW

        var img: CIImage
        switch p.upscale {
        case .ai:
            let up = try AIUpscaler.upscale(src, inputLongEdge: p.aiInput, model: p.aiModel)
            var ai = scaled(source(up), to: fullW)
            if p.aiTexture > 0 {
                let orig = scaled(source(src), to: fullW)
                ai = ai.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: orig, kCIInputTimeKey: p.aiTexture])
                    .cropped(to: ai.extent)
            }
            img = ai
        case .lanczos:
            img = scaled(source(src), to: fullW)
            if fullW > srcW * 1.05 {
                img = img.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.35, "inputRadius": 1.2 * fullW / srcW])
            }
        case .none:
            img = scaled(source(src), to: fullW)
        }
        img = grade(img, pipeline: job.pipeline, cubeSize: 65, extraSharpen: p.outputSharpen, faces: faces(img, pipeline: job.pipeline, key: nil))
        // centre crop
        let e = img.extent
        var cr = e
        if let r = p.crop.ratio {
            if r > e.width / e.height { let h = e.width / r; cr = CGRect(x: e.minX, y: e.midY - h / 2, width: e.width, height: h) }
            else { let w = e.height * r; cr = CGRect(x: e.midX - w / 2, y: e.minY, width: w, height: e.height) }
        }
        cr = cr.integral.intersection(e)
        let sixteen = p.bitDepth == 16 && p.format.supports16
        guard let cg = ctx.createCGImage(img, from: cr, format: sixteen ? .RGBA16 : .RGBA8, colorSpace: p.colorSpace.cgColorSpace)
        else { throw AnalysisError(message: "Randarea a eșuat") }
        try write(cg, to: job.url, preset: p, description: job.description)
    }

    func write(_ cg: CGImage, to url: URL, preset p: ExportPreset, description: String) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, p.format.utType.identifier as CFString, 1, nil)
        else { throw AnalysisError(message: "Nu pot scrie \(url.lastPathComponent)") }
        var props: [CFString: Any] = [:]
        if p.format.lossy { props[kCGImageDestinationLossyCompressionQuality] = p.quality }
        if p.embedMetadata {
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFSoftware: "FramePick", kCGImagePropertyTIFFImageDescription: description] as [CFString: Any]
            props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: description] as [CFString: Any]
        }
        if p.format == .tiff { props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5, kCGImagePropertyTIFFSoftware: "FramePick"] as [CFString: Any] }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        if !CGImageDestinationFinalize(dest) { throw AnalysisError(message: "Scrierea a eșuat: \(url.lastPathComponent)") }
    }
}

// MARK: - Real-ESRGAN (bundled, runs locally on the GPU through Vulkan/Metal)

enum AIUpscaler {
    static var binary: URL? {
        guard let r = Bundle.main.resourceURL?.appendingPathComponent("esrgan/realesrgan-ncnn-vulkan"),
              FileManager.default.isExecutableFile(atPath: r.path) else { return nil }
        return r
    }
    static var available: Bool { binary != nil }
    private static let lock = NSLock()   // one GPU job at a time

    static func upscale(_ cg: CGImage, inputLongEdge: Int, model: String) throws -> CGImage {
        guard let bin = binary else { throw AnalysisError(message: "Real-ESRGAN lipsește din aplicație") }
        lock.lock(); defer { lock.unlock() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("framepick-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let inURL = tmp.appendingPathComponent("in.png"), outURL = tmp.appendingPathComponent("out.png")
        // downscale input so ×4 lands near the wanted size
        let src = Renderer.shared.source(cg)
        let side = Double(max(cg.width, cg.height))
        let s = min(1, Double(inputLongEdge) / side)
        let small = Renderer.shared.scaled(src, to: Double(cg.width) * s)
        guard let smallCG = Renderer.shared.ctx.createCGImage(small, from: small.extent, format: .RGBA8, colorSpace: Renderer.shared.srgb)
        else { throw AnalysisError(message: "Pregătirea pentru AI a eșuat") }
        guard let d = CGImageDestinationCreateWithURL(inURL as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw AnalysisError(message: "tmp") }
        CGImageDestinationAddImage(d, smallCG, nil)
        CGImageDestinationFinalize(d)

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = ["-i", inURL.path, "-o", outURL.path, "-n", model, "-s", "4",
                          "-m", bin.deletingLastPathComponent().appendingPathComponent("models").path]
        proc.standardOutput = FileHandle.nullDevice
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        _ = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0,
              let isrc = CGImageSourceCreateWithURL(outURL as CFURL, nil),
              let out = CGImageSourceCreateImageAtIndex(isrc, 0, nil)
        else { throw AnalysisError(message: "Real-ESRGAN a eșuat (cod \(proc.terminationStatus))") }
        return out.asCodeValues
    }
}
