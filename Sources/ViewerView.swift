import SwiftUI
import AppKit

struct ViewerView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let f = state.selectedFrame { ViewerContent(frame: f) } else { Text("Nicio poză selectată").foregroundColor(.secondary) }
    }
}

struct ViewerContent: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    @State private var neighbours: [Int: NSImage] = [:]
    @State private var neighbourCenter = -1

    var clip: Clip? { state.clip(frame.clipID) }

    var body: some View {
        VStack(spacing: 0) {
            controls.padding(8)
            Divider()
            ZStack {
                Color.black
                if let img = state.previewImage {
                    if state.previewFull {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: img).interpolation(.none)
                                .frame(width: img.size.width, height: img.size.height)
                        }
                    } else {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    }
                } else { ProgressView() }
                if state.showBefore {
                    VStack { HStack { Text("ÎNAINTE").font(.caption.bold()).padding(6).background(.black.opacity(0.6)).foregroundColor(.white); Spacer() }; Spacer() }.padding(8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            if let m = clip?.metrics {
                ScoreStrip(metrics: m, stats: clip!.scoreStats, current: frame.frameIndex, motionWeight: Float(state.selection.motionWeight)) { i in
                    state.setFrame(frame, index: i)
                }
                .frame(height: 54)
                .padding(.horizontal, 8).padding(.top, 4)
                neighbourStrip(m)
                    .frame(height: 74)
                    .padding(.horizontal, 8).padding(.bottom, 6)
                HStack {
                    Text("Tot clipul").font(.caption)
                    Slider(value: Binding(get: { Double(frame.frameIndex) },
                                          set: { state.setFrame(frame, index: Int($0)) }),
                           in: 0...Double(max(m.count - 1, 1)))
                        .controlSize(.small)
                }.padding(.horizontal, 8).padding(.bottom, 6)
            }
        }
        .onAppear { state.schedulePreview(); loadNeighbours() }
        .onChange(of: frame.frameIndex) { _ in loadNeighbours() }
        .onChange(of: state.selectedFrameID) { _ in loadNeighbours() }
    }

    var controls: some View {
        HStack(spacing: 6) {
            Button { prevPhoto() } label: { Image(systemName: "chevron.up") }.help("Poza anterioară (↑)").keyboardShortcut(.upArrow, modifiers: [])
            Button { nextPhoto() } label: { Image(systemName: "chevron.down") }.help("Poza următoare (↓)").keyboardShortcut(.downArrow, modifiers: [])
            Divider().frame(height: 18)
            Button { state.step(frame, by: -10) } label: { Image(systemName: "backward.fill") }.help("−10 cadre (⇧←)").keyboardShortcut(.leftArrow, modifiers: [.shift])
            Button { state.step(frame, by: -1) } label: { Image(systemName: "backward.frame.fill") }.help("−1 cadru (←)").keyboardShortcut(.leftArrow, modifiers: [])
            VStack(spacing: 0) {
                Text(timecode(frame.time, fps: clip?.fps ?? 30)).font(.system(.callout, design: .monospaced))
                Text("cadru \(frame.frameIndex)").font(.caption2).foregroundColor(.secondary)
            }.frame(width: 120)
            Button { state.step(frame, by: 1) } label: { Image(systemName: "forward.frame.fill") }.help("+1 cadru (→)").keyboardShortcut(.rightArrow, modifiers: [])
            Button { state.step(frame, by: 10) } label: { Image(systemName: "forward.fill") }.help("+10 cadre (⇧→)").keyboardShortcut(.rightArrow, modifiers: [.shift])
            Button { state.jumpToSharpest(frame) } label: { Label("Cel mai clar ±1s", systemImage: "scope") }
                .help("Sare la cadrul cel mai clar din jur (S)").keyboardShortcut("s", modifiers: [])
            SharpBadge(score: frame.score)
            Spacer()
            Toggle(isOn: $frame.included) { Text("Inclusă") }.toggleStyle(.checkbox)
            Toggle("100%", isOn: $state.previewFull).toggleStyle(.button)
                .help("Verifică claritatea la rezoluție maximă")
                .onChange(of: state.previewFull) { _ in state.schedulePreview() }
            Menu {
                Button("Duplică ca poză nouă") { state.addFrame(after: frame) }
                Button("Șterge poza") { state.delete(frame) }
            } label: { Image(systemName: "ellipsis.circle") }.frame(width: 40)
        }
    }

    func neighbourStrip(_ m: FrameMetrics) -> some View {
        HStack(spacing: 4) {
            ForEach(-4...4, id: \.self) { d in
                let i = frame.frameIndex + d
                if i >= 0 && i < m.count {
                    let sel = d == 0
                    ZStack(alignment: .bottom) {
                        if let img = neighbours[i] { Image(nsImage: img).resizable().aspectRatio(16 / 9, contentMode: .fit) }
                        else { Rectangle().fill(Color.gray.opacity(0.2)).aspectRatio(16 / 9, contentMode: .fit) }
                        Text(d == 0 ? "acum" : (d > 0 ? "+\(d)" : "\(d)")).font(.caption2).padding(2)
                            .background(.black.opacity(0.6)).foregroundColor(.white)
                    }
                    .overlay(Rectangle().stroke(sel ? Color.accentColor : .clear, lineWidth: 2))
                    .onTapGesture { state.setFrame(frame, index: i) }
                }
            }
        }
    }

    func loadNeighbours() {
        guard let c = clip, let m = c.metrics else { return }
        let center = frame.frameIndex
        neighbourCenter = center
        let url = c.url, fps = c.fps
        let wanted = (-4...4).map { center + $0 }.filter { $0 >= 0 && $0 < m.count }
        neighbours = neighbours.filter { wanted.contains($0.key) }
        for i in wanted where neighbours[i] == nil {
            let t = m.times[i]
            DispatchQueue.global(qos: .utility).async {
                guard let cg = try? FrameSource.shared.image(url: url, time: t, fps: fps, maxSide: 240) else { return }
                DispatchQueue.main.async {
                    if neighbourCenter == center || abs(neighbourCenter - i) <= 4 { neighbours[i] = NSImage(cgImage: cg, size: .zero) }
                }
            }
        }
    }

    func prevPhoto() {
        guard let i = state.frames.firstIndex(where: { $0.id == frame.id }), i > 0 else { return }
        state.selectedFrameID = state.frames[i - 1].id; state.schedulePreview()
    }
    func nextPhoto() {
        guard let i = state.frames.firstIndex(where: { $0.id == frame.id }), i + 1 < state.frames.count else { return }
        state.selectedFrameID = state.frames[i + 1].id; state.schedulePreview()
    }
}

/// Bars of the sharpness score around the current frame (±2 s). Click a bar to jump to it.
struct ScoreStrip: View {
    let metrics: FrameMetrics
    let stats: ClipScoreStats
    let current: Int
    let motionWeight: Float
    let onPick: (Int) -> Void

    var range: ClosedRange<Int> {
        let n = Int((metrics.fps * 2).rounded())
        return max(0, current - n)...min(metrics.count - 1, current + n)
    }

    var body: some View {
        GeometryReader { geo in
            let r = range
            let count = r.count
            let bw = geo.size.width / CGFloat(max(count, 1))
            let scores = r.map { metrics.score($0, motionWeight: motionWeight, stats: stats) }
            let mn = scores.min() ?? 0, mx = max(scores.max() ?? 1, mn + 0.01)
            ZStack(alignment: .bottomLeading) {
                Canvas { ctx, size in
                    for (k, s) in scores.enumerated() {
                        let h = CGFloat((s - mn) / (mx - mn)) * (size.height - 12) + 2
                        let i = r.lowerBound + k
                        let col: Color = i == current ? .accentColor : (s >= scores.max()! - 0.001 ? .green : .gray.opacity(0.6))
                        ctx.fill(Path(CGRect(x: CGFloat(k) * bw, y: size.height - h, width: max(bw - 1, 1), height: h)), with: .color(col))
                    }
                }
                Text("claritate ±2 s — click pe o bară").font(.caption2).foregroundColor(.secondary).padding(.leading, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                let k = Int(v.location.x / bw)
                onPick(min(max(r.lowerBound + k, r.lowerBound), r.upperBound))
            })
        }
    }
}
