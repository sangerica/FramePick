import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CoreGraphics
import simd

final class ImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

final class Flag { private let l = NSLock(); private var v = false; var value: Bool { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } } }
final class Counter { private let l = NSLock(); private var v = 0.0; func inc() -> Double { l.lock(); defer { l.unlock() }; v += 1; return v } }

final class AppState: ObservableObject {
    @Published var clips: [Clip] = []
    @Published var frames: [SelectedFrame] = []
    @Published var look = LookSettings.christmasModel { didSet { if look != oldValue { lookChanged(old: oldValue) } } }
    @Published var selection = SelectionParams()
    @Published var selectedFrameID: UUID?
    @Published var exportPresets: [ExportPreset] = ExportPreset.defaults
    @Published var projectName = "Craciun"
    @Published var exportFolder: URL? = UserDefaults.standard.string(forKey: "exportFolder").map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
        didSet { UserDefaults.standard.set(exportFolder?.path, forKey: "exportFolder") }
    }
    @Published var status = ""
    @Published var refStats: RefStats?
    @Published var refImages: [NSImage] = []
    @Published var showBefore = false
    @Published var mode: CenterMode = .grid
    @Published var previewImage: NSImage?
    @Published var previewFull = false
    @Published var scopeImage: CGImage?
    @Published var exporting = false
    @Published var exportProgress = 0.0
    @Published var exportLog: [String] = []
    @Published var showExport = false
    @Published var projectURL: URL?

    @Published var cropping = false
    @Published var compare: CompareMode = .off
    @Published var beforeImage: NSImage?
    @Published var pickingWhite = false
    @Published var pickingColour = false
    @Published var selectedBand = 0
    @Published var clipboard: FrameOffsets?

    enum CenterMode: String { case grid, viewer, editor }
    enum CompareMode: String, CaseIterable { case off, split, sideBySide
        var label: String { switch self { case .off: return "După"; case .split: return "Împărțit"; case .sideBySide: return "Alăturat" } }
    }

    let cancelFlag = Flag()
    var exportCancelled: Bool { get { cancelFlag.value } set { cancelFlag.value = newValue } }
    private var smallSources: [UUID: CGImage] = [:]   // ~1280 px, for thumbnails/stats
    private var smallPixels: [UUID: PixelBuffer] = [:]
    private var faceRects: [UUID: [CGRect]] = [:]
    private let fullCache = NSCache<NSString, ImageBox>()
    let analysisCancel = Flag()
    @Published var analysisRunning = false
    /// Economic mode: one clip at a time, low priority, so the laptop stays cool and usable.
    @Published var gentleMode = UserDefaults.standard.object(forKey: "gentleMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(gentleMode, forKey: "gentleMode") }
    }
    @Published var lastAutosave: Date?
    @Published var recoverable: ProjectFile?
    private var lastAutosaveData: Data?
    private var autosaveTimer: Timer?
    private var regradeWork: DispatchWorkItem?
    private var previewWork: DispatchWorkItem?
    private let workQueue = DispatchQueue(label: "framepick.work", qos: .userInitiated, attributes: .concurrent)
    private let previewQueue = DispatchQueue(label: "framepick.preview", qos: .userInteractive)
    private let loadSemaphore = DispatchSemaphore(value: 3)

    init() {
        fullCache.countLimit = 6
        loadDefaultReferences()
        checkRecovery()
        // clips passed on launch (open FramePick.app --args clip.MP4 …)
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !args.isEmpty { DispatchQueue.main.async { self.addClips(args) } }
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.autosave() }
    }

    var selectedFrame: SelectedFrame? { frames.first { $0.id == selectedFrameID } }
    func clip(_ id: UUID) -> Clip? { clips.first { $0.id == id } }

    // MARK: clips & preselection

    /// Adding clips does not start any work: tick the clips, pick the parts you want, then press "Analizează".
    func addClips(_ urls: [URL]) {
        let exts = ["mp4", "mov", "m4v", "mxf", "mts", "avi", "mkv"]
        var cached = 0
        for u in urls where exts.contains(u.pathExtension.lowercased()) && !clips.contains(where: { $0.url == u }) {
            let c = Clip(url: u)
            if let i = try? VideoAnalyzer.info(url: u) { c.duration = i.duration; c.size = i.size; c.fps = i.fps }
            if let m = AnalysisCache.load(u, nil) { setMetrics(c, m); cached += 1 }
            clips.append(c)
        }
        clips.sort { $0.name < $1.name }
        let todo = clipsToAnalyze.count
        status = todo == 0 ? "Clipurile sunt deja analizate. Apasă „Selectează automat”."
            : "Bifează clipurile bune, alege bucata din fiecare (opțional), apoi apasă „Analizează”." + (cached > 0 ? " \(cached) erau deja analizate." : "")
    }

    func removeClip(_ c: Clip) {
        frames.removeAll { $0.clipID == c.id }
        clips.removeAll { $0.id == c.id }
    }

    var clipsToAnalyze: [Clip] { clips.filter { $0.use && $0.needsAnalysis && !$0.analyzing && $0.selectedDuration > 0.5 } }

    /// Minutes of video that "Analizează" would read.
    var analysisWorkSeconds: Double { clipsToAnalyze.reduce(0) { $0 + $1.selectedDuration } }

    func setRange(_ c: Clip, start: Double, end: Double) {
        c.rangeStart = max(0, min(start, c.duration - 1))
        c.rangeEnd = end >= c.duration - 0.05 ? 0 : max(end, c.rangeStart + 1)
        if c.needsAnalysis, let m = AnalysisCache.load(c.url, c.isFullRange ? nil : c.rangeStart...c.rangeEndValue) { setMetrics(c, m) }
        objectWillChange.send()
    }

    func analyzeSelected(then done: (() -> Void)? = nil) {
        let pending = clipsToAnalyze
        guard !pending.isEmpty else { done?(); return }
        for c in pending { c.analyzing = true; c.progress = 0; c.error = nil }
        analysisCancel.value = false
        analysisRunning = true
        let parallel = gentleMode ? 1 : 2
        status = "Analizez \(pending.count) clipuri…" + (gentleMode ? " (mod economic)" : "")
        Task.detached(priority: gentleMode ? .utility : .userInitiated) { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                var it = pending.makeIterator()
                func next() -> Clip? { it.next() }
                for _ in 0..<parallel { if let c = next() { group.addTask { await self?.analyze(c) } } }
                while await group.next() != nil { if let c = next() { group.addTask { await self?.analyze(c) } } }
            }
            await MainActor.run {
                guard let self else { return }
                self.analysisRunning = false
                for c in pending where c.analyzing { c.analyzing = false }
                self.status = self.analysisCancel.value ? "Analiză oprită. Ce s-a terminat rămâne salvat." : "Analiză terminată. Apasă „Selectează automat”."
                if !self.analysisCancel.value { done?() }
            }
        }
    }

    func stopAnalysis() { analysisCancel.value = true }

    private func analyze(_ c: Clip) async {
        let url = c.url
        let range: ClosedRange<Double>? = c.isFullRange ? nil : c.rangeStart...c.rangeEndValue
        if analysisCancel.value { return }
        do {
            var lastUI = Date.distantPast
            let cancel = analysisCancel
            let m = try VideoAnalyzer.analyze(url: url, range: range, progress: { p in
                if Date().timeIntervalSince(lastUI) > 0.25 {
                    lastUI = Date()
                    DispatchQueue.main.async { c.progress = p }
                }
            }, cancelled: { cancel.value })
            AnalysisCache.save(m, url, range)
            await MainActor.run { self.setMetrics(c, m) }
        } catch {
            await MainActor.run {
                c.analyzing = false
                if !(error is CancellationError) { c.error = error.localizedDescription }
            }
        }
    }

    /// New analysis for a clip; photos already chosen from it keep their moment.
    private func setMetrics(_ c: Clip, _ m: FrameMetrics) {
        c.metrics = m; c.fps = m.fps; c.analyzing = false; c.progress = 1
        c.scoreStats = m.scoreStats()
        for f in frames where f.clipID == c.id { f.frameIndex = m.index(nearest: f.time) }
        objectWillChange.send()
    }
    // MARK: selection

    func autoSelect() {
        multiSelection = []
        let picks = FrameSelector.select(clips: clips, params: selection)
        let order = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ($1.id, $0) })
        let sorted = picks.sorted { (order[$0.clipID] ?? 0, $0.time) < (order[$1.clipID] ?? 0, $1.time) }
        frames = sorted.map { p in let f = SelectedFrame(clipID: p.clipID, frameIndex: p.index, time: p.time); f.score = p.score; return f }
        smallSources.removeAll(); smallPixels.removeAll(); faceRects.removeAll()
        status = "Am selectat \(frames.count) cadre. Încarc…"
        for f in frames { loadSmall(f) }
        selectedFrameID = frames.first?.id
    }

    func sortFrames() {
        let order = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ($1.id, $0) })
        frames.sort { (order[$0.clipID] ?? 0, $0.time) < (order[$1.clipID] ?? 0, $1.time) }
    }

    func setFrame(_ f: SelectedFrame, index: Int) {
        guard let c = clip(f.clipID), let m = c.metrics, m.count > 0 else { return }
        let i = min(max(index, 0), m.count - 1)
        f.frameIndex = i
        f.time = m.times[i]
        f.score = m.score(i, motionWeight: Float(selection.motionWeight), stats: c.scoreStats)
        f.stats = nil
        smallSources[f.id] = nil; smallPixels[f.id] = nil; faceRects[f.id] = nil
        loadSmall(f)
        if f.id == selectedFrameID { schedulePreview() }
    }

    func step(_ f: SelectedFrame, by d: Int) { setFrame(f, index: f.frameIndex + d) }

    func jumpToSharpest(_ f: SelectedFrame, window: Double = 1.0) {
        guard let c = clip(f.clipID), let m = c.metrics else { return }
        setFrame(f, index: FrameSelector.sharpest(near: f.frameIndex, in: m, window: window, motionWeight: Float(selection.motionWeight)))
    }

    func addFrame(after f: SelectedFrame) {
        let n = SelectedFrame(clipID: f.clipID, frameIndex: f.frameIndex, time: f.time)
        n.score = f.score
        if let i = frames.firstIndex(where: { $0.id == f.id }) { frames.insert(n, at: i + 1) } else { frames.append(n) }
        loadSmall(n)
        selectedFrameID = n.id
    }

    func addFrame(clip c: Clip, index: Int) {
        guard let m = c.metrics, m.count > 0 else { return }
        let f = SelectedFrame(clipID: c.id, frameIndex: min(index, m.count - 1), time: m.times[min(index, m.count - 1)])
        frames.append(f); sortFrames(); loadSmall(f); selectedFrameID = f.id
    }

    func delete(_ f: SelectedFrame) {
        multiSelection.remove(f.id)
        let idx = frames.firstIndex { $0.id == f.id }
        frames.removeAll { $0.id == f.id }
        if selectedFrameID == f.id, let i = idx { selectedFrameID = frames.isEmpty ? nil : frames[min(i, frames.count - 1)].id }
    }

    // MARK: loading & grading

    private func loadSmall(_ f: SelectedFrame) {
        guard let c = clip(f.clipID) else { return }
        let url = c.url, t = f.time, fps = c.fps, id = f.id, idx = f.frameIndex
        let look = self.look
        workQueue.async { [weak self] in
            guard let self else { return }
            self.loadSemaphore.wait(); defer { self.loadSemaphore.signal() }
            guard let cg = try? FrameSource.shared.image(url: url, time: t, fps: fps, maxSide: 1280),
                  let px = cg.pixels(maxSide: 360) else { return }
            let faces = FaceFinder.faces(in: cg, w: px.w, h: px.h)
            var st = AutoAnalysis.measure(px, faces: faces, look: look)
            DispatchQueue.main.sync {
                guard f.frameIndex == idx, self.frames.contains(where: { $0.id == id }) else { return }
                self.smallSources[id] = cg; self.smallPixels[id] = px; self.faceRects[id] = faces
            }
            let ref = DispatchQueue.main.sync { self.refStats }
            let p0 = ColorPipeline(look: look, stats: st, offsets: f.offsets, ref: ref)
            st.lab = AutoAnalysis.labStats(px, pipeline: p0)
            let pipe = ColorPipeline(look: look, stats: st, offsets: f.offsets, ref: ref)
            let thumb = Renderer.shared.preview(cg, pipeline: pipe, maxSide: 480, faceKey: "\(id)-\(idx)-thumb")
            DispatchQueue.main.async {
                guard f.frameIndex == idx else { return }
                f.stats = st
                if let thumb { f.graded = NSImage(cgImage: thumb, size: .zero) }
                if id == self.selectedFrameID { self.schedulePreview() }
                let done = self.frames.filter { $0.stats != nil }.count
                self.status = done == self.frames.count ? "\(self.frames.count) poze gata." : "Încarc \(done)/\(self.frames.count)…"
            }
        }
    }

    func pipeline(for f: SelectedFrame) -> ColorPipeline {
        ColorPipeline(look: look, stats: f.stats ?? ImageStats(), offsets: f.offsets, ref: refStats)
    }

    private func lookChanged(old: LookSettings) {
        let remeasure = old.input != look.input || old.keepWarmth != look.keepWarmth || old.autoBrightnessTarget != look.autoBrightnessTarget
            || old.autoFaceExposure != look.autoFaceExposure || old.faceTargetL != look.faceTargetL
        if old.refPaths != look.refPaths { loadReferences() }
        schedulePreview()
        scheduleRegrade(remeasure: remeasure)
    }

    func offsetsChanged(_ f: SelectedFrame) {
        schedulePreview()
        regradeOne(f)
    }

    func scheduleRegrade(remeasure: Bool = false) {
        regradeWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.regradeAll(remeasure: remeasure) }
        regradeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    private func regradeAll(remeasure: Bool) {
        for f in frames { regradeOne(f, remeasure: remeasure) }
    }

    private func regradeOne(_ f: SelectedFrame, remeasure: Bool = false) {
        guard let cg = smallSources[f.id], let px = smallPixels[f.id] else { return }
        let look = self.look, ref = refStats, faces = faceRects[f.id] ?? [], offs = f.offsets
        let old = f.stats, idx = f.frameIndex
        workQueue.async {
            var st = (remeasure || old == nil) ? AutoAnalysis.measure(px, faces: faces, look: look) : old!
            st.lab = AutoAnalysis.labStats(px, pipeline: ColorPipeline(look: look, stats: st, offsets: offs, ref: ref))
            let pipe = ColorPipeline(look: look, stats: st, offsets: offs, ref: ref)
            let thumb = Renderer.shared.preview(cg, pipeline: pipe, maxSide: 480, faceKey: "\(f.id)-\(idx)-thumb")
            DispatchQueue.main.async {
                guard f.frameIndex == idx else { return }
                f.stats = st
                if let thumb { f.graded = NSImage(cgImage: thumb, size: .zero) }
            }
        }
    }

    func fullImage(url: URL, time: Double, fps: Double, key: String) -> CGImage? {
        let key = key as NSString
        if let b = fullCache.object(forKey: key) { return b.image }
        guard let img = try? FrameSource.shared.image(url: url, time: time, fps: fps) else { return nil }
        fullCache.setObject(ImageBox(img), forKey: key)
        return img
    }

    func schedulePreview() {
        previewWork?.cancel()
        guard let f = selectedFrame, f.stats != nil else { return }
        var po = f.offsets
        if cropping { po.crop.rect = CGRect(x: 0, y: 0, width: 1, height: 1) }   // show the whole straightened frame under the crop box
        let pipe = ColorPipeline(look: look, stats: f.stats ?? ImageStats(), offsets: po, ref: refStats)
        let before = showBefore, full = previewFull, id = f.id, idx = f.frameIndex
        let wantBefore = compare != .off && mode == .editor, crop = true
        let small = smallSources[f.id]
        let c = clip(f.clipID)
        let curl = c?.url, cfps = c?.fps ?? 30, ftime = f.time, key = "\(f.clipID)-\(f.frameIndex)"
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let src: CGImage?
            if full, let u = curl { src = self.fullImage(url: u, time: ftime, fps: cfps, key: key) ?? small } else { src = small }
            guard let s = src else { return }
            let side = full ? max(s.width, s.height) : 1600
            let fk = "\(key)-\(full ? "full" : "small")"
            let out = before ? Renderer.shared.preview(s, pipeline: pipe, maxSide: side, graded: false, applyCrop: crop)
                             : Renderer.shared.preview(s, pipeline: pipe, maxSide: side, applyCrop: crop, faceKey: fk)
            let bef = wantBefore ? Renderer.shared.preview(s, pipeline: pipe, maxSide: side, graded: false, applyCrop: crop) : nil
            let scope = out.flatMap { Renderer.shared.preview($0, pipeline: pipe, maxSide: 200, graded: false) }
            DispatchQueue.main.async {
                guard self.selectedFrameID == id, f.frameIndex == idx else { return }
                if let out { self.previewImage = NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height)) }
                self.scopeImage = scope
                self.beforeImage = bef.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            }
        }
        previewWork = w
        previewQueue.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    // MARK: group selection

    /// Photos picked together (⌘-click, ⇧-click or "Selectează asemănătoare"). Editing one of them edits all of them.
     var multiSelection: Set<UUID> = []
     var exportOnlySelection = false
    var groupActive: Bool { multiSelection.count > 1 }
    var groupFrames: [SelectedFrame] { frames.filter { multiSelection.contains($0.id) } }
    func inGroup(_ f: SelectedFrame) -> Bool { groupActive && multiSelection.contains(f.id) }

    /// Click on a photo: plain = only this one, ⌘ = add/remove, ⇧ = everything between.
    func click(_ f: SelectedFrame) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if multiSelection.isEmpty, let cur = selectedFrameID { multiSelection = [cur] }
            if multiSelection.contains(f.id) { multiSelection.remove(f.id) } else { multiSelection.insert(f.id) }
        } else if mods.contains(.shift), let cur = selectedFrameID,
                  let a = frames.firstIndex(where: { $0.id == cur }), let b = frames.firstIndex(where: { $0.id == f.id }) {
            multiSelection.formUnion(frames[min(a, b)...max(a, b)].map { $0.id })
        } else {
            multiSelection = []
        }
        selectedFrameID = f.id
        schedulePreview()
    }

    func selectAll() { multiSelection = Set(frames.map { $0.id }) }
    func selectNone() { multiSelection = [] }

    enum SimilarBy: String, CaseIterable, Identifiable {
        case exposure, colour, faces, noFaces, clip, moment, edited, notEdited
        var id: String { rawValue }
        var label: String {
            switch self {
            case .exposure: return "Aceeași expunere (la fel de luminoase/întunecate)"
            case .colour: return "Aceeași lumină / culoare"
            case .faces: return "Cu fețe"
            case .noFaces: return "Fără fețe"
            case .clip: return "Din același clip"
            case .moment: return "Din același moment (±30 s)"
            case .edited: return "Deja editate"
            case .notEdited: return "Needitate încă"
            }
        }
    }

    /// Selects every photo like the current one, measured on the untouched frames (so earlier edits do not matter).
    func selectSimilar(_ by: SimilarBy) {
        guard let ref = selectedFrame else { return }
        let rs = ref.stats
        func wbLog(_ s: ImageStats) -> (Double, Double) { (log(max(s.wbGains[0], 1e-3)), log(max(s.wbGains[2], 1e-3))) }
        let picked = frames.filter { f in
            switch by {
            case .exposure:
                guard let a = rs, let b = f.stats else { return f.id == ref.id }
                return abs(a.ev - b.ev) < 0.35
            case .colour:
                guard let a = rs, let b = f.stats else { return f.id == ref.id }
                let (ar, ab) = wbLog(a), (br, bb) = wbLog(b)
                return abs(ar - br) + abs(ab - bb) < 0.12
            case .faces: return !(faceRects[f.id] ?? []).isEmpty
            case .noFaces: return (faceRects[f.id] ?? []).isEmpty
            case .clip: return f.clipID == ref.clipID
            case .moment: return f.clipID == ref.clipID && abs(f.time - ref.time) <= 30
            case .edited: return !f.offsets.isZero
            case .notEdited: return f.offsets.isZero
            }
        }
        multiSelection = Set(picked.map { $0.id })
        if !multiSelection.contains(ref.id), let first = picked.first { selectedFrameID = first.id; schedulePreview() }
        status = "Am selectat (picked.count) poze: (by.label.lowercased())."
    }

    // MARK: editing

    /// Every change in the editor goes through here, so it can be undone. When the photo is part of a group, the same change goes to the whole group.
    func edit(_ f: SelectedFrame, _ change: (inout FrameOffsets) -> Void) {
        if inGroup(f) { for g in groupFrames { applyEdit(g, change) } } else { applyEdit(f, change) }
    }

    private func applyEdit(_ f: SelectedFrame, _ change: (inout FrameOffsets) -> Void) {
        let old = f.offsets
        var new = old
        change(&new)
        guard new != old else { return }
        if f.history.isEmpty { f.history = [HistoryEntry(label: "Original", offsets: old)]; f.historyIndex = 0 }
        f.history.removeSubrange((f.historyIndex + 1)...)
        let label = new.changeLabel(from: old)
        // dragging a slider makes many small changes: keep them as one step
        if f.historyIndex > 0, let last = f.history.last, last.label == label, Date().timeIntervalSince(last.date) < 1.5 {
            f.history[f.history.count - 1] = HistoryEntry(label: label, offsets: new)
        } else {
            f.history.append(HistoryEntry(label: label, offsets: new))
        }
        f.historyIndex = f.history.count - 1
        f.offsets = new
        offsetsChanged(f)
    }

    func canUndo(_ f: SelectedFrame) -> Bool { f.historyIndex > 0 }
    func canRedo(_ f: SelectedFrame) -> Bool { f.historyIndex >= 0 && f.historyIndex < f.history.count - 1 }

    func undo(_ f: SelectedFrame) {
        if inGroup(f) { for g in groupFrames { undoOne(g) } } else { undoOne(f) }
    }

    func redo(_ f: SelectedFrame) {
        if inGroup(f) { for g in groupFrames { redoOne(g) } } else { redoOne(f) }
    }

    private func undoOne(_ f: SelectedFrame) {
        guard canUndo(f) else { return }
        f.historyIndex -= 1
        f.offsets = f.history[f.historyIndex].offsets
        offsetsChanged(f)
    }

    private func redoOne(_ f: SelectedFrame) {
        guard canRedo(f) else { return }
        f.historyIndex += 1
        f.offsets = f.history[f.historyIndex].offsets
        offsetsChanged(f)
    }

    /// Back to what the automatic corrections and the chosen look give (keeps the crop).
    func resetEdits(_ f: SelectedFrame) {
        edit(f) { o in let c = o.crop; o = FrameOffsets(); o.crop = c }
    }

    func copyEdits(_ f: SelectedFrame) { clipboard = f.offsets; status = "Setări copiate. Apasă „Lipește” pe altă poză." }

    func pasteEdits(_ f: SelectedFrame) {
        guard let c = clipboard else { return }
        edit(f) { o in let crop = o.crop; o = c; o.crop = crop }
    }

    /// Same corrections on every photo. Each photo keeps its own crop and its own automatic exposure / white balance underneath.
    func applyToAll(from f: SelectedFrame) {
        let src = f.offsets
        var n = 0
        for g in frames where g.id != f.id {
            applyEdit(g) { o in let crop = o.crop; o = src; o.crop = crop }
            n += 1
        }
        status = "Am aplicat setările pozei pe încă \(n) poze."
    }

    /// White-balance eyedropper: `p` is a point in the shown photo (0...1, top-left origin).
    func pickWhite(_ f: SelectedFrame, at p: CGPoint) {
        guard let px = smallPixels[f.id] else { return }
        // undo the straighten/crop to find the point in the original frame
        let c = f.offsets.crop
        var x = c.rect.minX + p.x * c.rect.width, y = c.rect.minY + p.y * c.rect.height
        if c.angle != 0 {
            let W = Double(px.w), H = Double(px.h), a = -c.angle * .pi / 180
            let ux = x * W - W / 2, uy = (1 - y) * H - H / 2
            x = (ux * cos(a) - uy * sin(a) + W / 2) / W
            y = 1 - (ux * sin(a) + uy * cos(a) + H / 2) / H
        }
        let cx = min(max(Int(x * Double(px.w)), 0), px.w - 1), cy = min(max(Int(y * Double(px.h)), 0), px.h - 1)
        var s = V3.zero, n = 0.0
        for yy in max(0, cy - 2)...min(px.h - 1, cy + 2) {
            for xx in max(0, cx - 2)...min(px.w - 1, cx + 2) { s += CM.decode(px.rgb(yy * px.w + xx), look.input); n += 1 }
        }
        guard n > 0, s.x > 1e-4, s.z > 1e-4 else { return }
        var g = V3(s.y / s.x, 1, s.y / s.z)
        g = simd_clamp(g, V3(repeating: 0.4), V3(repeating: 2.5))
        g = g / simd_dot(CM.lumaW, g)
        let lookTemp = look.temperature, lookTint = look.tint
        edit(f) { o in o.wbGains = [g.x, g.y, g.z]; o.temperature = 6500 - lookTemp; o.tint = -lookTint }
        pickingWhite = false
    }

    /// "Click pe culoare": which of the 8 colour bands is under point `p` (0...1, top-left, in the shown photo).
    func colourBand(_ f: SelectedFrame, at p: CGPoint) -> Int? {
        guard let px = smallPixels[f.id] else { return nil }
        let c = f.offsets.crop
        let x = c.rect.minX + p.x * c.rect.width, y = c.rect.minY + p.y * c.rect.height
        let cx = min(max(Int(x * Double(px.w)), 0), px.w - 1), cy = min(max(Int(y * Double(px.h)), 0), px.h - 1)
        var s = V3.zero, n = 0.0
        for yy in max(0, cy - 1)...min(px.h - 1, cy + 1) {
            for xx in max(0, cx - 1)...min(px.w - 1, cx + 1) { s += px.rgb(yy * px.w + xx); n += 1 }
        }
        let lab = pipeline(for: f).labBeforeRef(s / n)
        guard (lab.y * lab.y + lab.z * lab.z).squareRoot() > 0.015 else { return nil }   // grey: no colour to pick
        var h = atan2(lab.z, lab.y) * 180 / .pi
        if h < 0 { h += 360 }
        return hslBandCenters.indices.min { abs(angleDiff(h, hslBandCenters[$0])) < abs(angleDiff(h, hslBandCenters[$1])) }
    }

    // MARK: my styles

    @Published var userStyles: [LookSettings] = AppState.loadUserStyles()

    private static var stylesURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("FramePick", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("stilurile-mele.json")
    }

    private static func loadUserStyles() -> [LookSettings] {
        guard let d = try? Data(contentsOf: stylesURL) else { return [] }
        return (try? JSONDecoder().decode([LookSettings].self, from: d)) ?? []
    }

    private func persistStyles() { try? JSONEncoder().encode(userStyles).write(to: Self.stylesURL, options: .atomic) }

    /// The colour work of this photo becomes a style (for all photos). The photo keeps only its exposure, white balance, faces and crop,
    /// so nothing is applied twice.
    func saveStyle(from f: SelectedFrame, name: String) {
        let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Stilul meu \(userStyles.count + 1)" : name
        let style = f.offsets.bakedStyle(from: look, name: n)
        userStyles.removeAll { $0.name == n }
        userStyles.append(style)
        persistStyles()
        edit(f) { $0 = $0.withoutColourWork }
        applyStyle(style)
        status = "Stilul „\(n)” e salvat și pus pe toate pozele."
    }

    func applyStyle(_ s: LookSettings) {
        var l = s
        l.refPaths = look.refPaths; l.input = look.input; l.output = look.output
        look = l
    }

    func deleteStyle(_ s: LookSettings) {
        userStyles.removeAll { $0.name == s.name }
        persistStyles()
    }

    func setCrop(_ f: SelectedFrame, aspect: CropAspect) {
        let ia = imageAspect(f)
        edit(f) { o in o.crop.aspect = aspect; o.crop.rect = CropSettings.centred(aspect: aspect, angle: o.crop.angle, imageAspect: ia) }
    }

    func setAngle(_ f: SelectedFrame, _ a: Double) {
        let ia = imageAspect(f)
        edit(f) { o in
            o.crop.angle = clampD(a, -15, 15)
            let fit = CropSettings.centred(aspect: o.crop.aspect, angle: o.crop.angle, imageAspect: ia)
            // keep the user's framing when it still fits, otherwise shrink to the largest clean one
            if o.crop.rect.width > fit.width + 1e-6 || o.crop.rect.height > fit.height + 1e-6 || o.crop.angle == 0 && o.crop.aspect == .original {
                o.crop.rect = fit
            }
        }
    }

    func autoStraighten(_ f: SelectedFrame) {
        guard let cg = smallSources[f.id] else { return }
        if let a = Straighten.horizon(cg) { setAngle(f, a); status = String(format: "Îndreptat cu %.1f°.", a) }
        else { status = "Nu am găsit o linie de orizont în poză." }
    }

    /// Move the crop frame (normalised delta), staying inside the photo.
    func moveCrop(_ f: SelectedFrame, to rect: CGRect) {
        edit(f) { o in
            var r = rect
            r.origin.x = clampD(r.origin.x, 0, 1 - r.width)
            r.origin.y = clampD(r.origin.y, 0, 1 - r.height)
            o.crop.rect = r
        }
    }

    func imageAspect(_ f: SelectedFrame) -> Double {
        if let c = clip(f.clipID), c.size.height > 0 { return Double(c.size.width / c.size.height) }
        return 16.0 / 9
    }

    func selectNext(_ d: Int) {
        guard let f = selectedFrame, let i = frames.firstIndex(where: { $0.id == f.id }) else { return }
        let j = i + d
        guard j >= 0 && j < frames.count else { return }
        selectedFrameID = frames[j].id
        schedulePreview()
    }

    // MARK: references

    func loadDefaultReferences() { loadReferences() }

    func loadReferences() {
        var urls: [URL] = look.refPaths.map { URL(fileURLWithPath: $0) }
        if urls.isEmpty, let dir = Bundle.main.resourceURL?.appendingPathComponent("References"),
           let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            urls = items.filter { ["jpg", "jpeg", "png", "heic", "tif", "tiff"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
        }
        let imgs: [CGImage] = urls.compactMap { u in
            guard let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                              kCGImageSourceThumbnailMaxPixelSize: 800,
                                                              kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        }
        refImages = imgs.map { NSImage(cgImage: $0, size: .zero) }
        refStats = AutoAnalysis.refStats(imgs)
        scheduleRegrade()
        schedulePreview()
    }

    func chooseReferences() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image]
        p.message = "Alege pozele model (după ele se potrivește culoarea)"
        if p.runModal() == .OK { look.refPaths = p.urls.map { $0.path } }
    }

    // MARK: export

    func startExport(then done: ((Bool) -> Void)? = nil) {
        guard let folder = exportFolder else { done?(false); return }
        let presets = exportPresets.filter { $0.enabled }
        let list = frames.filter { $0.included && (!exportOnlySelection || !groupActive || multiSelection.contains($0.id)) }
        guard !presets.isEmpty, !list.isEmpty else { status = "Nimic de exportat (bifează un preset și cel puțin o poză)."; done?(false); return }
        exporting = true; exportCancelled = false; exportProgress = 0; exportLog = []
        let name = projectName.isEmpty ? "Proiect" : projectName
        let digits = max(2, String(list.count).count)
        var jobs: [(SelectedFrame, ExportPreset, URL, Int)] = []
        for p in presets {
            let dir = p.subfolder.isEmpty ? folder : folder.appendingPathComponent(p.subfolder)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, f) in list.enumerated() {
                let c = clip(f.clipID)
                var n = p.naming
                let tc = timecode(f.time, fps: c?.fps ?? 30).replacingOccurrences(of: ":", with: "-")
                n = n.replacingOccurrences(of: "{proiect}", with: name)
                    .replacingOccurrences(of: "{nr}", with: String(format: "%0\(digits)d", i + 1))
                    .replacingOccurrences(of: "{clip}", with: c?.url.deletingPathExtension().lastPathComponent ?? "clip")
                    .replacingOccurrences(of: "{tc}", with: tc)
                    .replacingOccurrences(of: "{cadru}", with: String(f.frameIndex))
                    .replacingOccurrences(of: "{preset}", with: p.name)
                n = n.replacingOccurrences(of: "/", with: "-")
                jobs.append((f, p, dir.appendingPathComponent(n).appendingPathExtension(p.format.ext), i))
            }
        }
        let total = Double(jobs.count)
        let pipes = Dictionary(uniqueKeysWithValues: list.map { ($0.id, pipeline(for: $0)) })
        let clipInfo = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, ($0.url, $0.fps, $0.name)) })
        Task.detached(priority: .userInitiated) { [weak self] in
            let counter = Counter()
            let aiJobs = jobs.filter { $0.1.upscale == .ai }
            let otherJobs = jobs.filter { $0.1.upscale != .ai }
            let run: ((SelectedFrame, ExportPreset, URL, Int)) -> Void = { job in
                let (f, p, url, _) = job
                if self?.cancelFlag.value ?? true { return }
                guard let info = clipInfo[f.clipID], let pipe = pipes[f.id] else { return }
                var msg: String
                do {
                    let img = try FrameSource.shared.image(url: info.0, time: f.time, fps: info.1)
                    let desc = "\(info.2) \(timecode(f.time, fps: info.1))"
                    try Renderer.shared.export(.init(source: img, pipeline: pipe, preset: p, url: url, description: desc))
                    msg = "✓ \(p.subfolder.isEmpty ? "" : p.subfolder + "/")\(url.lastPathComponent)"
                } catch { msg = "✗ \(url.lastPathComponent): \(error.localizedDescription)" }
                let d = counter.inc()
                DispatchQueue.main.async {
                    self?.exportProgress = d / total
                    self?.exportLog.append(msg)
                }
            }
            let q = OperationQueue()
            q.maxConcurrentOperationCount = 3
            for j in otherJobs { q.addOperation { run(j) } }
            q.waitUntilAllOperationsAreFinished()
            for j in aiJobs { run(j) }
            await MainActor.run {
                self?.exporting = false
                self?.status = (self?.exportCancelled ?? false) ? "Export oprit." : "Export terminat în \(folder.path)"
                NSWorkspace.shared.activateFileViewerSelecting([folder])
                done?(!(self?.exportCancelled ?? true))
            }
        }
    }

    // MARK: quick mode

    enum QuickStep: Int { case idle, analysing, selecting, preparing, exporting, done, failed }
    @Published var showQuick = false
    @Published var quickStep: QuickStep = .idle
    @Published var quickMessage = ""
    private var quickTimer: Timer?
    private var quickLastDone = -1, quickStill = 0.0

    var quickRunning: Bool { quickStep != .idle && quickStep != .done && quickStep != .failed }

    /// One button: analyse the ticked clips → pick the photos → put the style on → export everything. No other click needed.
    func runQuick(count: Int, style: LookSettings) {
        guard clips.contains(where: { $0.use }) else { quickFail("Bifează cel puțin un clip."); return }
        guard exportFolder != nil else { quickFail("Alege folderul de export."); return }
        if !exportPresets.contains(where: { $0.enabled }), !exportPresets.isEmpty { exportPresets[0].enabled = true }
        selection.count = count
        applyStyle(style)
        multiSelection = []
        exportOnlySelection = false
        quickStep = .analysing
        quickMessage = "Analizez clipurile bifate…"
        analyzeSelected { [weak self] in self?.quickSelect() }
    }

    private func quickSelect() {
        guard quickStep == .analysing else { return }
        quickStep = .selecting
        quickMessage = "Aleg cele mai clare \(selection.count) poze…"
        autoSelect()
        guard !frames.isEmpty else { quickFail("N-am găsit poze clare în bucățile alese."); return }
        quickStep = .preparing
        // wait until every photo has its automatic corrections (exposure, white balance, skin), or nothing moves for 60 s
        quickLastDone = -1; quickStill = 0
        quickTimer?.invalidate()
        quickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            guard self.quickStep == .preparing else { t.invalidate(); return }
            let done = self.frames.filter { $0.stats != nil }.count
            self.quickMessage = "Corectez automat expunerea, albul și pielea: \(done)/\(self.frames.count)"
            if done == self.quickLastDone { self.quickStill += 0.5 } else { self.quickStill = 0; self.quickLastDone = done }
            if done == self.frames.count || self.quickStill >= 60 {
                t.invalidate()
                self.quickExport()
            }
        }
    }

    private func quickExport() {
        quickStep = .exporting
        quickMessage = "Export…"
        startExport { [weak self] ok in
            guard let self else { return }
            if ok {
                self.quickStep = .done
                self.quickMessage = "Gata! \(self.frames.filter { $0.included }.count) poze în \(self.exportFolder?.path ?? "")"
            } else if self.quickStep == .exporting {
                self.quickFail(self.status)
            }
        }
    }

    func stopQuick() {
        quickTimer?.invalidate()
        stopAnalysis()
        exportCancelled = true
        quickStep = .idle
        quickMessage = "Oprit. Ce s-a făcut rămâne (analiza, pozele alese)."
    }

    private func quickFail(_ m: String) { quickStep = .failed; quickMessage = m }

    // MARK: project files

    func projectFile(includeMetrics: Bool) -> ProjectFile {
        ProjectFile(
            clips: clips.map { .init(id: $0.id, path: $0.url.path, metrics: includeMetrics ? $0.metrics : nil,
                                     use: $0.use, rangeStart: $0.rangeStart, rangeEnd: $0.rangeEnd) },
            frames: frames.map { .init(id: $0.id, clipID: $0.clipID, frameIndex: $0.frameIndex, time: $0.time, offsets: $0.offsets, included: $0.included, score: $0.score) },
            look: look, selection: selection)
    }

    func saveProject(saveAs: Bool = false) {
        var url = projectURL
        if url == nil || saveAs {
            let p = NSSavePanel()
            p.allowedContentTypes = [.json]
            p.nameFieldStringValue = projectName + ".framepick.json"
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        do {
            let data = try JSONEncoder().encode(projectFile(includeMetrics: true))
            try data.write(to: url, options: .atomic)
            projectURL = url
            projectName = url.deletingPathExtension().deletingPathExtension().lastPathComponent
            persistPresets()
            status = "Proiect salvat: \(url.lastPathComponent)"
        } catch { status = "Eroare la salvare: \(error.localizedDescription)" }
    }

    var exportPresetsData: Data? { try? JSONEncoder().encode(exportPresets) }

    func openProject() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(ProjectFile.self, from: data) else { return }
        load(file)
        projectURL = url
        projectName = url.deletingPathExtension().deletingPathExtension().lastPathComponent
    }

    private func load(_ file: ProjectFile) {
        clips = file.clips.map { e in
            let c = Clip(url: URL(fileURLWithPath: e.path), id: e.id)
            if let i = try? VideoAnalyzer.info(url: c.url) { c.duration = i.duration; c.size = i.size; c.fps = i.fps }
            else { c.error = "Fișierul nu mai e aici: \(e.path)" }
            c.use = e.use ?? true
            c.rangeStart = e.rangeStart ?? 0
            c.rangeEnd = e.rangeEnd ?? 0
            let range: ClosedRange<Double>? = c.isFullRange ? nil : c.rangeStart...c.rangeEndValue
            if let m = e.metrics ?? AnalysisCache.load(c.url, range) ?? AnalysisCache.load(c.url, nil) {
                c.metrics = m; c.scoreStats = m.scoreStats(); c.progress = 1; c.fps = m.fps
            }
            return c
        }
        look = file.look
        selection = file.selection
        frames = file.frames.map { e in
            let f = SelectedFrame(clipID: e.clipID, frameIndex: e.frameIndex, time: e.time, id: e.id)
            f.offsets = e.offsets; f.included = e.included; if let s = e.score { f.score = s }
            return f
        }
        smallSources.removeAll(); smallPixels.removeAll(); faceRects.removeAll()
        for f in frames { loadSmall(f) }
        selectedFrameID = frames.first?.id
        lastAutosaveData = try? JSONEncoder().encode(projectFile(includeMetrics: false))
    }

    // MARK: autosave

    static var autosaveURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("FramePick", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("salvare-automata.framepick.json")
    }

    private struct AutosaveMeta: Codable { var projectPath: String?; var name: String }
    private static var autosaveMetaURL: URL { autosaveURL.deletingLastPathComponent().appendingPathComponent("salvare-automata.info.json") }

    /// Runs every 5 s; writes only when something changed. Analysis results are kept separately (AnalysisCache), so this file stays small.
    func autosave() {
        guard !clips.isEmpty || !frames.isEmpty else { return }
        guard let data = try? JSONEncoder().encode(projectFile(includeMetrics: false)), data != lastAutosaveData else { return }
        do {
            try data.write(to: Self.autosaveURL, options: .atomic)
            let meta = AutosaveMeta(projectPath: projectURL?.path, name: projectName)
            try? JSONEncoder().encode(meta).write(to: Self.autosaveMetaURL, options: .atomic)
            // a project the user saved before is kept up to date too
            if let u = projectURL, let full = try? JSONEncoder().encode(projectFile(includeMetrics: true)) { try? full.write(to: u, options: .atomic) }
            lastAutosaveData = data
            lastAutosave = Date()
        } catch { status = "Salvarea automată a eșuat: \(error.localizedDescription)" }
    }

    private func checkRecovery() {
        guard let d = try? Data(contentsOf: Self.autosaveURL), let f = try? JSONDecoder().decode(ProjectFile.self, from: d),
              !f.clips.isEmpty else { return }
        recoverable = f
    }

    var recoverableSummary: String {
        guard let f = recoverable else { return "" }
        return "\(f.clips.count) clipuri, \(f.frames.count) poze"
    }

    func recover() {
        guard let f = recoverable else { return }
        recoverable = nil
        load(f)
        if let d = try? Data(contentsOf: Self.autosaveMetaURL), let meta = try? JSONDecoder().decode(AutosaveMeta.self, from: d) {
            projectName = meta.name
            if let p = meta.projectPath, FileManager.default.fileExists(atPath: p) { projectURL = URL(fileURLWithPath: p) }
        }
        status = "Am redeschis lucrul de data trecută."
    }

    func discardRecovery() {
        recoverable = nil   // the old file stays until new work overwrites it
    }
    func saveLook() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = look.name + ".look.json"
        guard p.runModal() == .OK, let u = p.url, let d = try? JSONEncoder().encode(look) else { return }
        try? d.write(to: u)
    }

    func openLook() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url, let d = try? Data(contentsOf: u),
              let l = try? JSONDecoder().decode(LookSettings.self, from: d) else { return }
        look = l
    }

    func loadSavedPresets() {
        if let d = UserDefaults.standard.data(forKey: "exportPresets"), let p = try? JSONDecoder().decode([ExportPreset].self, from: d), !p.isEmpty {
            exportPresets = p
        }
    }
    func persistPresets() { UserDefaults.standard.set(exportPresetsData, forKey: "exportPresets") }
}
