import Foundation
import AVFoundation
import CoreVideo
import Vision
import CryptoKit

struct AnalysisError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum VideoAnalyzer {
    static let aw = 640

    struct Info { var duration: Double; var size: CGSize; var fps: Double }

    static func info(url: URL) throws -> Info {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { throw AnalysisError(message: "Fișierul nu are pistă video") }
        let s = track.naturalSize.applying(track.preferredTransform)
        return Info(duration: asset.duration.seconds, size: CGSize(width: abs(s.width), height: abs(s.height)),
                    fps: Double(track.nominalFrameRate > 0 ? track.nominalFrameRate : 30))
    }

    /// Decodes every frame (scaled down) and measures sharpness, motion, brightness and a small signature.
    /// `range`: only this part of the clip (seconds); nil = all of it.
    static func analyze(url: URL, range: ClosedRange<Double>? = nil, progress: @escaping (Double) -> Void, cancelled: @escaping () -> Bool) throws -> FrameMetrics {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { throw AnalysisError(message: "Fișierul nu are pistă video") }
        let full = max(asset.duration.seconds, 0.001)
        let r0 = max(range?.lowerBound ?? 0, 0), r1 = min(range?.upperBound ?? full, full)
        let duration = max(r1 - r0, 0.001)
        let ns = track.naturalSize
        let ah = max(2, Int((Double(aw) * Double(ns.height) / Double(max(ns.width, 1)) / 2).rounded()) * 2)
        let reader = try AVAssetReader(asset: asset)
        if r0 > 0 || r1 < full {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: r0, preferredTimescale: 600_000), duration: CMTime(seconds: duration, preferredTimescale: 600_000))
        }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: aw,
            kCVPixelBufferHeightKey as String: ah,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw AnalysisError(message: "Nu pot citi video-ul") }
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? AnalysisError(message: "Nu pot porni decodarea") }

        var m = FrameMetrics()
        m.fps = Double(track.nominalFrameRate > 0 ? track.nominalFrameRate : 30)
        var luma = [Float](repeating: 0, count: aw * ah)
        var small = [Float](repeating: 0, count: 80 * 45)
        var prevSmall = [Float](repeating: 0, count: 80 * 45)
        var hasPrev = false
        var frameNo = 0
        var rows: [(Double, Float, Float, Float, Float, [UInt8])] = []
        rows.reserveCapacity(Int(duration * m.fps) + 10)

        while let sb = out.copyNextSampleBuffer() {
            if cancelled() { reader.cancelReading(); throw CancellationError() }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            let pw = CVPixelBufferGetWidthOfPlane(pb, 0), ph = CVPixelBufferGetHeightOfPlane(pb, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self) {
                downsample(base, pw, ph, stride, into: &luma, aw, ah)
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)

            let sharp = sharpness(luma, aw, ah)
            shrink(luma, aw, ah, into: &small)
            var motion: Float = 0
            if hasPrev {
                var d: Float = 0
                for i in 0..<small.count { d += abs(small[i] - prevSmall[i]) }
                motion = d / Float(small.count)
            }
            var s: Float = 0, s2: Float = 0
            for v in small { s += v; s2 += v * v }
            let mean = s / Float(small.count)
            let sd = sqrt(max(s2 / Float(small.count) - mean * mean, 0))
            var sig = [UInt8](repeating: 0, count: 64)
            for gy in 0..<8 {
                for gx in 0..<8 {
                    var a: Float = 0, c: Float = 0
                    let x0 = gx * 10, x1 = x0 + 10
                    let y0 = gy * 45 / 8, y1 = (gy + 1) * 45 / 8
                    for y in y0..<y1 { for x in x0..<x1 { a += small[y * 80 + x]; c += 1 } }
                    sig[gy * 8 + gx] = UInt8(min(255, max(0, a / max(c, 1))))
                }
            }
            rows.append((t, sharp, motion, mean, sd, sig))
            swap(&small, &prevSmall)
            hasPrev = true
            frameNo += 1
            if frameNo % 30 == 0 { progress(min(max((t - r0) / duration, 0), 1)) }
        }
        if reader.status == .failed { throw reader.error ?? AnalysisError(message: "Eroare la decodare") }
        rows.sort { $0.0 < $1.0 }
        // first frame has no motion reference: copy from the second
        if rows.count > 1 { rows[0].2 = rows[1].2 }
        for r in rows {
            m.times.append(r.0); m.sharp.append(r.1); m.motion.append(r.2); m.luma.append(r.3); m.stdev.append(r.4)
            m.sig.append(contentsOf: r.5)
        }
        progress(1)
        return m
    }

    /// Box-average any luma plane size into aw×ah.
    static func downsample(_ src: UnsafePointer<UInt8>, _ pw: Int, _ ph: Int, _ stride: Int, into dst: inout [Float], _ w: Int, _ h: Int) {
        if pw == w && ph == h {
            for y in 0..<h { let r = src + y * stride; for x in 0..<w { dst[y * w + x] = Float(r[x]) } }
            return
        }
        let fx = Double(pw) / Double(w), fy = Double(ph) / Double(h)
        let step = max(1, Int(fx / 3))  // sample a sub-grid inside each box for speed
        for y in 0..<h {
            let sy0 = Int(Double(y) * fy), sy1 = max(sy0 + 1, min(ph, Int(Double(y + 1) * fy)))
            for x in 0..<w {
                let sx0 = Int(Double(x) * fx), sx1 = max(sx0 + 1, min(pw, Int(Double(x + 1) * fx)))
                var a = 0, c = 0
                var yy = sy0
                while yy < sy1 {
                    let r = src + yy * stride
                    var xx = sx0
                    while xx < sx1 { a += Int(r[xx]); c += 1; xx += step }
                    yy += step
                }
                dst[y * w + x] = Float(a) / Float(max(c, 1))
            }
        }
    }

    static func shrink(_ src: [Float], _ w: Int, _ h: Int, into dst: inout [Float]) {
        for y in 0..<45 {
            let y0 = y * h / 45, y1 = max(y0 + 1, (y + 1) * h / 45)
            for x in 0..<80 {
                let x0 = x * w / 80, x1 = max(x0 + 1, (x + 1) * w / 80)
                var a: Float = 0
                for yy in y0..<y1 { for xx in x0..<x1 { a += src[yy * w + xx] } }
                dst[y * 80 + x] = a / Float((y1 - y0) * (x1 - x0))
            }
        }
    }

    /// Laplacian energy per tile; the mean of the best 20% tiles (where the subject is) is the score.
    static func sharpness(_ l: [Float], _ w: Int, _ h: Int) -> Float {
        let tx = 16, ty = 9
        let tw = w / tx, th = h / ty
        var tiles = [Float](repeating: 0, count: tx * ty)
        l.withUnsafeBufferPointer { p in
            for j in 0..<ty {
                for i in 0..<tx {
                    var e: Float = 0
                    let y0 = max(1, j * th), y1 = min(h - 1, (j + 1) * th)
                    let x0 = max(1, i * tw), x1 = min(w - 1, (i + 1) * tw)
                    for y in y0..<y1 {
                        let r = y * w
                        for x in x0..<x1 {
                            let c = p[r + x]
                            let lap = 4 * c - p[r + x - 1] - p[r + x + 1] - p[r - w + x] - p[r + w + x]
                            e += lap * lap
                        }
                    }
                    tiles[j * tx + i] = e / Float(max((y1 - y0) * (x1 - x0), 1))
                }
            }
        }
        tiles.sort(by: >)
        let k = max(1, tiles.count / 5)
        return tiles[0..<k].reduce(0, +) / Float(k)
    }
}

// MARK: - Frame extraction

final class FrameSource {
    static let shared = FrameSource()
    private var assets: [URL: AVURLAsset] = [:]
    private let lock = NSLock()

    private func asset(_ url: URL) -> AVURLAsset {
        lock.lock(); defer { lock.unlock() }
        if let a = assets[url] { return a }
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        assets[url] = a
        return a
    }

    /// Exact frame at presentation time `time` (frame-accurate).
    func image(url: URL, time: Double, fps: Double, maxSide: Int? = nil) throws -> CGImage {
        let gen = AVAssetImageGenerator(asset: asset(url))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        if let m = maxSide { gen.maximumSize = CGSize(width: m, height: m) }
        let t = CMTime(seconds: time + 0.25 / max(fps, 1), preferredTimescale: 600_000)
        return try gen.copyCGImage(at: t, actualTime: nil)
    }
}

enum FaceFinder {
    /// Face rectangles in pixel coordinates (top-left origin) of an image of size w×h.
    static func faces(in cg: CGImage, w: Int, h: Int) -> [CGRect] {
        let req = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([req])
        guard let res = req.results else { return [] }
        return res.map { o in
            let b = o.boundingBox
            return CGRect(x: b.minX * Double(w), y: (1 - b.maxY) * Double(h), width: b.width * Double(w), height: b.height * Double(h))
        }
    }
}

// MARK: - Automatic selection

enum FrameSelector {
    struct Pick { var clipID: UUID; var index: Int; var time: Double; var score: Float }

    static func quotas(_ clips: [Clip], total: Int, exponent: Double, fair: Bool) -> [UUID: Int] {
        let ready = clips.filter { $0.use && $0.metrics != nil && $0.selectedDuration > 0.5 }
        guard !ready.isEmpty else { return [:] }
        let w = ready.map { fair ? pow(max($0.selectedDuration, 1), exponent) : max($0.selectedDuration, 1) }
        let sum = w.reduce(0, +)
        var q = w.map { Double(total) * $0 / sum }
        var base = q.map { max(1, Int($0)) }
        while base.reduce(0, +) > total, let i = base.indices.max(by: { base[$0] < base[$1] }) { base[i] -= 1 }
        while base.reduce(0, +) < total {
            let i = q.indices.max(by: { q[$0] - Double(base[$0]) < q[$1] - Double(base[$1]) })!
            base[i] += 1; q[i] = Double(base[i])
        }
        var r: [UUID: Int] = [:]
        for (c, n) in zip(ready, base) { r[c.id] = n }
        return r
    }

    static func select(clips: [Clip], params: SelectionParams) -> [Pick] {
        let q = quotas(clips, total: params.count, exponent: params.durationExponent, fair: params.fairPerClip)
        var picks: [Pick] = []
        var chosenSigs: [(Clip, Int)] = []
        let divThresh = Float(params.diversity * 14)
        for clip in clips {
            guard let m = clip.metrics, let quota = q[clip.id], quota > 0, m.count > 2 else { continue }
            let st = m.scoreStats()
            let mw = Float(params.motionWeight)
            let scores = (0..<m.count).map { m.score($0, motionWeight: mw, stats: st) }
            let t0 = max(m.times.first ?? 0, clip.rangeStart), t1 = min(m.times.last ?? 0, clip.rangeEndValue)
            guard t1 > t0 + 0.7 else { continue }
            let span = max(t1 - t0, 0.001)
            var chosenHere: [Int] = []
            for s in 0..<quota {
                let a = t0 + span * Double(s) / Double(quota), b = t0 + span * Double(s + 1) / Double(quota)
                var idx = (0..<m.count).filter { m.times[$0] >= a && m.times[$0] < b && m.times[$0] > t0 + 0.3 && m.times[$0] < t1 - 0.3 }
                idx = idx.filter { Double(m.luma[$0]) >= params.minLuma }
                idx.sort { scores[$0] > scores[$1] }
                func gapOK(_ i: Int) -> Bool { chosenHere.allSatisfy { abs(m.times[$0] - m.times[i]) >= params.minGap } }
                func divOK(_ i: Int) -> Bool {
                    chosenSigs.allSatisfy { (c, j) in
                        guard let cm = c.metrics else { return true }
                        if c === clip { return m.sigDistance(i, j) >= divThresh }
                        return sigDistance(m, i, cm, j) >= divThresh
                    }
                }
                let pick = idx.first(where: { gapOK($0) && divOK($0) }) ?? idx.first(where: gapOK)
                if let p = pick {
                    chosenHere.append(p)
                    chosenSigs.append((clip, p))
                    picks.append(Pick(clipID: clip.id, index: p, time: m.times[p], score: scores[p]))
                }
            }
        }
        return picks
    }

    static func sigDistance(_ a: FrameMetrics, _ i: Int, _ b: FrameMetrics, _ j: Int) -> Float {
        let x = i * 64, y = j * 64
        guard x + 64 <= a.sig.count, y + 64 <= b.sig.count else { return 255 }
        var d = 0
        for k in 0..<64 { d += abs(Int(a.sig[x + k]) - Int(b.sig[y + k])) }
        return Float(d) / 64
    }

    /// Best-scoring frame within ±window seconds of index.
    static func sharpest(near index: Int, in m: FrameMetrics, window: Double, motionWeight: Float) -> Int {
        let st = m.scoreStats()
        let t = m.times[index]
        var best = index, bs = -Float.infinity
        var i = index
        while i > 0 && m.times[i - 1] >= t - window { i -= 1 }
        while i < m.count && m.times[i] <= t + window {
            let s = m.score(i, motionWeight: motionWeight, stats: st)
            if s > bs { bs = s; best = i }
            i += 1
        }
        return best
    }
}

// MARK: - Analysis cache (a clip is never analysed twice)

enum AnalysisCache {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("FramePick/Analiza", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Same file (path, size, date) and same part → same key.
    static func key(_ url: URL, _ r: ClosedRange<Double>?) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return nil }
        let part = r.map { String(format: "%.3f-%.3f", $0.lowerBound, $0.upperBound) } ?? "tot"
        let s = "\(url.path)|\(size)|\(date.timeIntervalSince1970)|\(part)"
        return SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func load(_ url: URL, _ r: ClosedRange<Double>?) -> FrameMetrics? {
        guard let k = key(url, r), let d = try? Data(contentsOf: folder.appendingPathComponent(k + ".json")) else { return nil }
        return try? JSONDecoder().decode(FrameMetrics.self, from: d)
    }

    static func save(_ m: FrameMetrics, _ url: URL, _ r: ClosedRange<Double>?) {
        guard let k = key(url, r), let d = try? JSONEncoder().encode(m) else { return }
        try? d.write(to: folder.appendingPathComponent(k + ".json"), options: .atomic)
    }
}
