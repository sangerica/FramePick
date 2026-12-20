import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Group {
            if state.mode == .editor, state.selectedFrame != nil {
                VStack(spacing: 0) {
                    CenterToolbar()
                    Divider()
                    EditorView()
                    Divider()
                    statusBar
                }
            } else { mainLayout }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { state.addClips(expandFolders([url])) } }
                }
            }
            return true
        }
        .sheet(isPresented: $state.showExport) { ExportView().environmentObject(state) }
        .sheet(isPresented: $state.showQuick) { QuickView().environmentObject(state) }
        .alert("Continui de unde ai rămas?", isPresented: Binding(get: { state.recoverable != nil }, set: { _ in })) {
            Button("Da, redeschide") { state.recover() }
            Button("Nu, proiect nou", role: .cancel) { state.discardRecovery() }
        } message: {
            Text("Am găsit lucrul de data trecută (\(state.recoverableSummary)), salvat automat.")
        }
    }

    var mainLayout: some View {
        HSplitView {
            SidebarView()
                .frame(minWidth: 250, idealWidth: 270, maxWidth: 340)
            VStack(spacing: 0) {
                CenterToolbar()
                Divider()
                Group {
                    if state.mode == .viewer, state.selectedFrame != nil { ViewerView() }
                    else { GridView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                statusBar
            }
            .frame(minWidth: 560)
            InspectorView()
                .frame(minWidth: 320, idealWidth: 350, maxWidth: 440)
        }
    }

    var statusBar: some View {
        HStack {
            Text(state.status).font(.caption).foregroundColor(.secondary).lineLimit(1)
            Spacer()
            if let d = state.lastAutosave {
                Text("Salvat automat \(d.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }
}

struct CenterToolbar: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 10) {
            Picker("", selection: $state.mode) {
                Label("Grilă", systemImage: "square.grid.3x3").tag(AppState.CenterMode.grid)
                Label("Cadru", systemImage: "film").tag(AppState.CenterMode.viewer)
                Label("Editare", systemImage: "slider.horizontal.3").tag(AppState.CenterMode.editor)
            }
            .pickerStyle(.segmented).frame(width: 220).labelsHidden()
            .onChange(of: state.mode) { m in
                if m != .grid, state.selectedFrameID == nil { state.selectedFrameID = state.frames.first?.id }
                if m != .editor { state.cropping = false; state.pickingWhite = false; state.pickingColour = false } else { state.showBefore = false }
                state.schedulePreview()
            }
            Text("\(state.frames.filter { $0.included }.count)/\(state.frames.count) poze")
                .font(.callout).foregroundColor(.secondary).fixedSize()
            Spacer()
            if state.mode != .editor {
            Toggle("Înainte", isOn: $state.showBefore)
                .toggleStyle(.button)
                .fixedSize()
                .help("Arată cadrul needitat")
                .onChange(of: state.showBefore) { _ in state.schedulePreview() }
            }
            Button { state.showQuick = true } label: { Label("Mod rapid", systemImage: "bolt.fill") }
                .fixedSize()
                .help("Un singur buton: analizează, alege pozele, pune stilul și exportă")
                .disabled(state.clips.isEmpty)
            Button { state.exportOnlySelection = state.groupActive; state.showExport = true } label: { Label(state.groupActive ? "Exportă selecția" : "Exportă", systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(state.frames.isEmpty)
        }
        .padding(8)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Clipuri").font(.headline)
                Spacer()
                Button { addClips() } label: { Image(systemName: "plus") }.help("Adaugă clipuri sau un folder")
            }.padding(10)
            if state.clips.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "film.stack").font(.system(size: 34)).foregroundColor(.secondary)
                    Text("Trage aici videoclipurile\nsau un folder cu ele").multilineTextAlignment(.center).foregroundColor(.secondary)
                    Button("Alege clipuri…") { addClips() }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            List {
                ForEach(state.clips) { c in ClipRow(clip: c) }
            }
            .listStyle(.sidebar)
            .frame(minHeight: 140)
            if !state.clips.isEmpty {
                Divider()
                AnalysisPanel().padding(10)
            }
            Divider()
            SelectionPanel().padding(10)
        }
    }

    func addClips() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .folder]
        if p.runModal() == .OK { state.addClips(expandFolders(p.urls)) }
    }
}

/// Analysis only starts when asked, and only for ticked clips / chosen parts.
struct AnalysisPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.analysisRunning {
                Button(role: .destructive) { state.stopAnalysis() } label: {
                    Label("Oprește analiza", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                Text("Ce s-a terminat rămâne salvat; nu se mai analizează a doua oară.").font(.caption2).foregroundColor(.secondary)
            } else {
                let n = state.clipsToAnalyze.count
                Button { state.analyzeSelected() } label: {
                    Label(n == 0 ? "Totul e analizat" : "Analizează \(n) clipuri · \(dur(state.analysisWorkSeconds)) video",
                          systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(n == 0)
            }
            Toggle("Mod economic (nu încinge laptopul)", isOn: $state.gentleMode)
                .disabled(state.analysisRunning)
                .help("Analizează câte un clip pe rând, cu prioritate mică. Merge mai încet, dar laptopul rămâne rece și poți lucra în paralel.")
        }
    }
    func dur(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

struct ClipRow: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var clip: Clip
    @State private var showRange = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Toggle("", isOn: Binding(get: { clip.use }, set: { clip.use = $0; state.objectWillChange.send() }))
                .labelsHidden().toggleStyle(.checkbox)
                .help("Bifează doar clipurile din care vrei poze")
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(clip.name).font(.callout).lineLimit(1)
                    Spacer()
                    Text(fmt(clip.duration)).font(.caption).foregroundColor(.secondary)
                }
                if let e = clip.error { Text(e).font(.caption2).foregroundColor(.red) }
                else if clip.analyzing { ProgressView(value: clip.progress).controlSize(.small) }
                else {
                    HStack(spacing: 4) {
                        Button { showRange = true } label: {
                            Text(clip.isFullRange ? "Tot clipul" : "\(fmt(clip.rangeStart))–\(fmt(clip.rangeEndValue))")
                                .font(.caption2)
                        }
                        .buttonStyle(.link)
                        .help("Alege doar bucata din clip care contează")
                        .popover(isPresented: $showRange) { RangePicker(clip: clip).environmentObject(state) }
                        Text("·").font(.caption2).foregroundColor(.secondary)
                        Text(clip.needsAnalysis ? "neanalizat" : "analizat")
                            .font(.caption2).foregroundColor(clip.needsAnalysis ? .orange : .secondary)
                    }
                }
            }
        }
        .opacity(clip.use ? 1 : 0.45)
        .contextMenu {
            Button("Alege bucata din clip…") { showRange = true }
            Button("Elimină clipul") { state.removeClip(clip) }
            Button("Arată în Finder") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
        }
    }
    func fmt(_ d: Double) -> String { String(format: "%d:%02d", Int(d) / 60, Int(d) % 60) }
}

/// Start/end of the part of a clip to analyse, with a picture of each end.
struct RangePicker: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var clip: Clip
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var startImg: NSImage?
    @State private var endImg: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ce bucată din \(clip.name) analizez?").font(.headline)
            HStack(spacing: 10) {
                picture(startImg, "Început \(fmt(start))")
                picture(endImg, "Sfârșit \(fmt(end))")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Început").font(.caption)
                Slider(value: $start, in: 0...max(clip.duration, 1), onEditingChanged: { if !$0 { load(start, isStart: true) } })
                Text("Sfârșit").font(.caption)
                Slider(value: $end, in: 0...max(clip.duration, 1), onEditingChanged: { if !$0 { load(end, isStart: false) } })
            }
            Text("Analizez \(fmt(max(end - start, 0))) din \(fmt(clip.duration)). Restul clipului nu se mai citește deloc.")
                .font(.caption).foregroundColor(.secondary)
            HStack {
                Button("Tot clipul") { start = 0; end = clip.duration; load(start, isStart: true); load(end, isStart: false) }
                Spacer()
                Button("Aplică") { state.setRange(clip, start: min(start, end), end: max(start, end)) }
                    .buttonStyle(.borderedProminent)
                    .disabled(abs(end - start) < 1)
            }
        }
        .padding(14)
        .frame(width: 440)
        .onAppear {
            start = clip.rangeStart; end = clip.rangeEndValue
            load(start, isStart: true); load(end, isStart: false)
        }
    }

    func picture(_ img: NSImage?, _ label: String) -> some View {
        VStack(spacing: 3) {
            ZStack {
                Rectangle().fill(Color.black)
                if let img { Image(nsImage: img).resizable().aspectRatio(contentMode: .fit) }
            }.frame(width: 200, height: 112)
            Text(label).font(.caption.monospacedDigit())
        }
    }

    func load(_ t: Double, isStart: Bool) {
        let url = clip.url, fps = clip.fps, tt = min(max(t, 0), max(clip.duration - 1 / max(fps, 1), 0))
        DispatchQueue.global(qos: .userInitiated).async {
            let cg = try? FrameSource.shared.image(url: url, time: tt, fps: fps, maxSide: 400)
            DispatchQueue.main.async {
                let img = cg.map { NSImage(cgImage: $0, size: .zero) }
                if isStart { startImg = img } else { endImg = img }
            }
        }
    }

    func fmt(_ d: Double) -> String { String(format: "%d:%02d", Int(d) / 60, Int(d) % 60) }
}

struct SelectionPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Selecție automată").font(.headline)
            HStack {
                Text("Număr poze")
                Spacer()
                TextField("", value: $state.selection.count, format: .number).frame(width: 56).multilineTextAlignment(.trailing)
                Stepper("", value: $state.selection.count, in: 1...2000).labelsHidden()
            }
            SliderRow(label: "Distanță minimă (s)", value: $state.selection.minGap, range: 0...20, def: 2, fmt: "%.1f")
            SliderRow(label: "Diversitate cadre", value: $state.selection.diversity, range: 0...1.5, def: 0.5)
            SliderRow(label: "Penalizare mișcare", value: $state.selection.motionWeight, range: 0...3, def: 1)
            SliderRow(label: "Luminozitate minimă", value: $state.selection.minLuma, range: 0...80, def: 18, fmt: "%.0f")
            SliderRow(label: "Echilibru clipuri", value: $state.selection.durationExponent, range: 0...1, def: 0.6)
                .help("0 = același număr de poze din fiecare clip, 1 = proporțional cu durata")
            Button {
                state.autoSelect()
                state.mode = .grid
            } label: {
                Label("Selectează automat", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!state.clips.contains { $0.use && $0.metrics != nil })
        }
    }
}

// MARK: - Grid

struct GridView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if state.frames.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 44)).foregroundColor(.secondary)
                Text("Adaugă clipuri, așteaptă analiza, apoi apasă „Selectează automat”.").foregroundColor(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                GroupBar().padding(.horizontal, 10).padding(.vertical, 6)
                Divider()
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                        ForEach(Array(state.frames.enumerated()), id: \.element.id) { i, f in
                            FrameCell(frame: f, number: i + 1)
                        }
                    }.padding(10)
                }
            }
        }
    }
}

/// Group selection: pick similar photos with one click, then edit or export just them.
struct GroupBar: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(AppState.SimilarBy.allCases) { s in Button(s.label) { state.selectSimilar(s) } }
            } label: { Label("Selectează asemănătoare cu poza curentă", systemImage: "rectangle.stack.badge.plus") }
            .frame(width: 300)
            .disabled(state.selectedFrame == nil)
            Button("Toate") { state.selectAll() }
            Button("Niciuna") { state.selectNone() }.disabled(state.multiSelection.isEmpty)
            Spacer()
            if state.groupActive {
                Text("\(state.multiSelection.count) poze selectate").font(.callout.bold())
                Button { if !state.multiSelection.contains(state.selectedFrameID ?? UUID()) { state.selectedFrameID = state.groupFrames.first?.id }; state.mode = .editor } label: {
                    Label("Editează-le împreună", systemImage: "slider.horizontal.3")
                }
                Button { state.exportOnlySelection = true; state.showExport = true } label: {
                    Label("Exportă doar selecția", systemImage: "square.and.arrow.up")
                }.buttonStyle(.borderedProminent)
            } else {
                Text("⌘-click sau ⇧-click pentru mai multe poze").font(.caption).foregroundColor(.secondary)
            }
        }
        .controlSize(.small)
    }
}

struct FrameCell: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    let number: Int

    var body: some View {
        let selected = state.selectedFrameID == frame.id
        let grouped = state.groupActive && state.multiSelection.contains(frame.id)
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.black.opacity(0.85)).aspectRatio(16 / 9, contentMode: .fit)
                if let img = frame.graded {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text("\(number)").font(.caption.bold()).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.6)).foregroundColor(.white).cornerRadius(4).padding(4)
            }
            .opacity(frame.included ? 1 : 0.35)
            HStack(spacing: 6) {
                Toggle("", isOn: $frame.included).labelsHidden().toggleStyle(.checkbox)
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.clip(frame.clipID)?.name ?? "").font(.caption).lineLimit(1)
                    Text(timecode(frame.time, fps: state.clip(frame.clipID)?.fps ?? 30)).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
                }
                Spacer()
                SharpBadge(score: frame.score)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.25) : (grouped ? Color.accentColor.opacity(0.12) : Color.gray.opacity(0.08))))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : (grouped ? Color.accentColor.opacity(0.6) : .clear), lineWidth: 2))
        .overlay(alignment: .topTrailing) {
            if grouped { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor).background(Circle().fill(Color.white)).padding(10) }
        }
        .onTapGesture(count: 2) { state.selectedFrameID = frame.id; state.mode = .editor; state.schedulePreview() }
        .simultaneousGesture(TapGesture().onEnded { state.click(frame) })
        .help("⌘-click: adaugi la selecție · ⇧-click: selectezi un șir · dublu-click: editezi")
        .contextMenu {
            Button("Editează") { state.selectedFrameID = frame.id; state.mode = .editor; state.schedulePreview() }
            Button("Alege alt cadru (blur)") { state.selectedFrameID = frame.id; state.mode = .viewer; state.schedulePreview() }
            Button("Cel mai clar cadru din ±1 s") { state.jumpToSharpest(frame) }
            Button("Duplică (alt moment din jur)") { state.addFrame(after: frame) }
            Divider()
            Button("Șterge") { state.delete(frame) }
        }
    }
}

struct SharpBadge: View {
    let score: Float
    var body: some View {
        let c: Color = score > 0.8 ? .green : (score > 0 ? .yellow : .orange)
        Text(String(format: "%.1f", score))
            .font(.caption2.monospacedDigit().bold())
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(c.opacity(0.25)).foregroundColor(c).cornerRadius(4)
            .help("Scor claritate (mai mare = mai clar, fără motion blur)")
    }
}

// MARK: - Reusable controls

struct SliderRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var def: Double = 0
    var fmt: String = "%.2f"
    var onCommit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text(String(format: fmt, value)).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: $value, in: range, onEditingChanged: { editing in if !editing { onCommit?() } })
                .controlSize(.small)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { value = def; onCommit?() }
        .help("Dublu-click pentru valoarea implicită")
    }
}
