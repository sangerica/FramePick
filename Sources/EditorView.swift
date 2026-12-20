import SwiftUI
import AppKit

/// Simple photo editor: big photo, a few plain-language sliders, one-click styles, crop, undo, "apply to all".
struct EditorView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let f = state.selectedFrame {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    EditorToolbar(frame: f).padding(8)
                    Divider()
                    EditorCanvas(frame: f)
                    Divider()
                    Filmstrip().frame(height: 92)
                }
                Divider()
                EditorPanel(frame: f).frame(width: 330)
            }
            .onAppear { state.schedulePreview() }
        } else {
            Text("Alege o poză din grilă").foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct EditorToolbar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    var body: some View {
        HStack(spacing: 8) {
            Button { state.selectNext(-1) } label: { Image(systemName: "chevron.left") }
                .help("Poza anterioară (↑)").keyboardShortcut(.upArrow, modifiers: [])
            Button { state.selectNext(1) } label: { Image(systemName: "chevron.right") }
                .help("Poza următoare (↓)").keyboardShortcut(.downArrow, modifiers: [])
            if let i = state.frames.firstIndex(where: { $0.id == frame.id }) {
                Text("Poza \(i + 1) din \(state.frames.count)").font(.callout).foregroundColor(.secondary)
            }
            if state.inGroup(frame) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.stack.fill")
                    Text("Editezi \(state.multiSelection.count) poze deodată")
                    Button("Doar poza asta") { state.selectNone() }.controlSize(.small)
                }
                .font(.callout.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.25)))
            }
            Spacer()
            Picker("", selection: $state.compare) {
                ForEach(AppState.CompareMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 230)
            .help("Compară cu poza needitată")
            .onChange(of: state.compare) { _ in state.schedulePreview() }
            Toggle("100%", isOn: $state.previewFull).toggleStyle(.button)
                .help("Mărire la rezoluția reală")
                .onChange(of: state.previewFull) { _ in state.schedulePreview() }
            Toggle("Inclusă la export", isOn: $frame.included).toggleStyle(.checkbox)
        }
    }
}

// MARK: - Photo area

struct EditorCanvas: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(white: 0.08)
                if let after = state.previewImage {
                    if state.previewFull && !state.cropping {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: after).interpolation(.none).frame(width: after.size.width, height: after.size.height)
                        }
                    } else if state.compare == .sideBySide, let before = state.beforeImage, !state.cropping {
                        HStack(spacing: 6) {
                            labelled(before, "ÎNAINTE")
                            labelled(after, "DUPĂ")
                        }.padding(10)
                    } else {
                        let r = fitRect(after.size, in: geo.size, pad: 14)
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: after).resizable().frame(width: r.width, height: r.height)
                            if state.compare == .split, let before = state.beforeImage, !state.cropping {
                                Image(nsImage: before).resizable().frame(width: r.width, height: r.height)
                                    .mask(HStack(spacing: 0) { Rectangle().frame(width: r.width * split); Spacer(minLength: 0) })
                                splitHandle(r)
                            }
                            if state.cropping { CropOverlay(frame: frame, size: r.size) }
                        }
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                        .overlay(eyedropper(r))
                    }
                } else { ProgressView() }
                if state.pickingWhite || state.pickingColour {
                    VStack {
                        Text(state.pickingWhite ? "Dă click pe ceva care ar trebui să fie alb sau gri (o barbă, o cămașă, un perete)" : "Dă click pe culoarea pe care vrei s-o schimbi (ex. roșul costumului)")
                            .font(.callout).padding(8).background(.black.opacity(0.75)).foregroundColor(.white).cornerRadius(6)
                        Spacer()
                    }.padding(10)
                }
            }
        }
    }

    func labelled(_ img: NSImage, _ t: String) -> some View {
        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            .overlay(alignment: .topLeading) {
                Text(t).font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.65)).foregroundColor(.white).cornerRadius(4).padding(8)
            }
    }

    func splitHandle(_ r: CGRect) -> some View {
        let x = r.width * split
        return ZStack {
            Rectangle().fill(Color.white).frame(width: 2, height: r.height).position(x: x, y: r.height / 2)
            Circle().fill(Color.white).frame(width: 28, height: 28)
                .overlay(Image(systemName: "arrow.left.and.right").font(.caption.bold()).foregroundColor(.black))
                .position(x: x, y: r.height / 2)
            Text("ÎNAINTE").font(.caption.bold()).padding(4).background(.black.opacity(0.6)).foregroundColor(.white).position(x: 34, y: 16)
            Text("DUPĂ").font(.caption.bold()).padding(4).background(.black.opacity(0.6)).foregroundColor(.white).position(x: r.width - 26, y: 16)
        }
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in split = min(max(v.location.x / r.width, 0), 1) })
    }

    @ViewBuilder func eyedropper(_ r: CGRect) -> some View {
        if state.pickingWhite || state.pickingColour {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                    let p = CGPoint(x: (v.location.x - r.minX) / r.width, y: (v.location.y - r.minY) / r.height)
                    guard (0...1).contains(p.x) && (0...1).contains(p.y) else { return }
                    if state.pickingWhite { state.pickWhite(frame, at: p) }
                    else { if let b = state.colourBand(frame, at: p) { state.selectedBand = b }; state.pickingColour = false }
                })
                .onHover { inside in if inside { NSCursor.crosshair.push() } else { NSCursor.pop() } }
        }
    }
}

func fitRect(_ img: CGSize, in box: CGSize, pad: CGFloat) -> CGRect {
    let bw = max(box.width - 2 * pad, 10), bh = max(box.height - 2 * pad, 10)
    let s = min(bw / max(img.width, 1), bh / max(img.height, 1))
    let w = img.width * s, h = img.height * s
    return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
}

/// Crop box over the whole (straightened) photo: drag inside to move it, drag the corner to resize (keeps its shape).
struct CropOverlay: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    let size: CGSize
    @State private var start: CGRect?

    var body: some View {
        let r = frame.offsets.crop.rect
        let box = CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(box) }
                .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
            Path { p in
                for k in 1...2 {
                    let x = box.minX + box.width * CGFloat(k) / 3, y = box.minY + box.height * CGFloat(k) / 3
                    p.move(to: CGPoint(x: x, y: box.minY)); p.addLine(to: CGPoint(x: x, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y))
                }
            }.stroke(Color.white.opacity(0.5), lineWidth: 1)
            Rectangle().stroke(Color.white, lineWidth: 2).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
            Rectangle().fill(Color.white.opacity(0.001)).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                .gesture(DragGesture().onChanged { v in
                    if start == nil { start = r }
                    guard let s = start else { return }
                    state.moveCrop(frame, to: s.offsetBy(dx: v.translation.width / size.width, dy: v.translation.height / size.height))
                }.onEnded { _ in start = nil })
            Circle().fill(Color.white).frame(width: 16, height: 16).offset(x: box.maxX - 8, y: box.maxY - 8)
                .gesture(DragGesture().onChanged { v in
                    if start == nil { start = r }
                    guard let s = start else { return }
                    let k = max(0.15, min((s.width + v.translation.width / size.width) / s.width, 1 / max(s.width, s.height)))
                    var n = CGRect(x: s.minX, y: s.minY, width: s.width * k, height: s.height * k)
                    if n.maxX > 1 || n.maxY > 1 { let f = min((1 - s.minX) / s.width, (1 - s.minY) / s.height); n.size = CGSize(width: s.width * f, height: s.height * f) }
                    state.moveCrop(frame, to: n)
                }.onEnded { _ in start = nil })
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

struct Filmstrip: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(state.frames.enumerated()), id: \.element.id) { i, f in
                        FilmCell(frame: f, number: i + 1).id(f.id)
                    }
                }.padding(8)
            }
            .onChange(of: state.selectedFrameID) { id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
        }
    }
}

struct FilmCell: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    let number: Int
    var body: some View {
        let sel = state.selectedFrameID == frame.id
        VStack(spacing: 2) {
            ZStack {
                Rectangle().fill(Color.black)
                if let g = frame.graded { Image(nsImage: g).resizable().aspectRatio(contentMode: .fit) }
            }
            .frame(width: 104, height: 58)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(sel ? Color.accentColor : (state.inGroup(frame) ? Color.accentColor.opacity(0.5) : .clear), lineWidth: 2))
            HStack(spacing: 3) {
                Text("\(number)").font(.caption2)
                if !frame.offsets.isZero { Image(systemName: "slider.horizontal.3").font(.system(size: 8)).help("Poză editată") }
            }.foregroundColor(.secondary)
        }
        .opacity(frame.included ? 1 : 0.35)
        .onTapGesture { state.click(frame) }
        .help("⌘-click: adaugi la grup · ⇧-click: un șir de poze")
    }
}

// MARK: - Right panel

struct EditorPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    @State private var confirmAll = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { state.resetEdits(frame) } label: { Label("Auto", systemImage: "wand.and.stars").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .help("Șterge ce ai mutat tu pe această poză; rămân corecțiile automate și stilul ales")
                Button { state.undo(frame) } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!state.canUndo(frame)).help(undoHelp)
                Button { state.redo(frame) } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!state.canRedo(frame)).help("Refă (⇧⌘Z)")
            }.padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    styles
                    group("Lumină") {
                        slider("Luminozitate", \.exposure, -2...2, fmt: "%+.2f")
                        slider("Contrast", \.contrast, -0.6...0.6)
                        slider("Zone luminoase", \.highlights, -1...1)
                        slider("Zone întunecate", \.shadows, -1...1)
                    }
                    group("Culoare") {
                        slider("Căldură", \.temperature, -2500...2500, fmt: "%+.0f K")
                        slider("Tentă (verde ↔ roz)", \.tint, -60...60, fmt: "%+.0f")
                        slider("Culori", \.vibrance, -1...1)
                        Button { state.pickingWhite.toggle(); state.pickingColour = false } label: {
                            Label(state.pickingWhite ? "Click pe poză…" : "Pipetă: alege ceva alb", systemImage: "eyedropper")
                        }
                        .controlSize(.small)
                        .help("Corectează culoarea după un obiect care ar trebui să fie alb sau gri")
                    }
                    group("Fețe") {
                        slider("Lumină pe fețe", \.faceLight, 0...1, fmt: "%.2f")
                        slider("Netezire piele", \.skinSmooth, 0...1, fmt: "%.2f")
                        Text("Fețele se găsesc automat. Pielea e protejată și de stilul ales.").font(.caption2).foregroundColor(.secondary)
                    }
                    cropGroup
                    Divider()
                    AdvancedColorSection(frame: frame)
                }.padding(12)
            }
            Divider()
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button("Copiază") { state.copyEdits(frame) }.frame(maxWidth: .infinity).help("Copiază setările acestei poze")
                    Button("Lipește") { state.pasteEdits(frame) }.frame(maxWidth: .infinity).disabled(state.clipboard == nil)
                }
                HStack(spacing: 6) {
                    Button { confirmAll = true } label: { Text("Aplică la toate pozele").frame(maxWidth: .infinity) }
                        .help("Pune aceleași setări (și culoarea avansată) pe toate pozele; fiecare își păstrează decupajul")
                    Button { state.exportOnlySelection = state.inGroup(frame); state.showExport = true } label: {
                        Label(state.inGroup(frame) ? "Exportă grupul" : "Exportă tot", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                        .buttonStyle(.borderedProminent)
                        .help("Exportă dintr-o dată toate pozele bifate, în formatele alese (⌘E)")
                }
            }
            .padding(10)
            .alert("Aplici setările acestei poze pe toate celelalte \(max(state.frames.count - 1, 0)) poze?", isPresented: $confirmAll) {
                Button("Aplică") { state.applyToAll(from: frame) }
                Button("Renunță", role: .cancel) {}
            } message: { Text("Poți anula pe fiecare poză cu ⌘Z. Decupajul fiecărei poze rămâne cum e.") }
        }
    }

    var undoHelp: String {
        frame.historyIndex > 0 ? "Anulează: \(frame.history[frame.historyIndex].label) (⌘Z)" : "Nimic de anulat"
    }

    var styles: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Stil").font(.subheadline.bold())
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(LookPreset.builtIn) { p in styleButton(p.look, mine: false) }
                ForEach(state.userStyles, id: \.name) { s in styleButton(s, mine: true) }
            }
            Text("Stilul se aplică la toate pozele. Setările de mai jos sunt doar pentru poza asta.")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    func styleButton(_ s: LookSettings, mine: Bool) -> some View {
        let on = state.look.name == s.name
        return Button { state.applyStyle(s) } label: {
            HStack(spacing: 3) {
                if mine { Image(systemName: "person.fill").font(.system(size: 8)) }
                Text(s.name).font(.caption).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.15)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.accentColor : .clear))
        .contextMenu { if mine { Button("Șterge stilul") { state.deleteStyle(s) } } }
    }

    var cropGroup: some View {
        group("Decupare și îndreptare") {
            Toggle(isOn: Binding(get: { state.cropping }, set: { state.cropping = $0; state.schedulePreview() })) {
                Label(state.cropping ? "Gata cu decuparea" : "Decupează", systemImage: "crop")
            }.toggleStyle(.button)
            Picker("Format", selection: Binding(get: { frame.offsets.crop.aspect }, set: { state.setCrop(frame, aspect: $0) })) {
                ForEach(CropAspect.allCases) { Text($0.label).tag($0) }
            }
            SliderRow(label: "Unghi (°)", value: Binding(get: { frame.offsets.crop.angle }, set: { state.setAngle(frame, $0) }),
                      range: -15...15, def: 0, fmt: "%+.1f")
            HStack {
                Button("Îndreaptă automat") { state.autoStraighten(frame) }
                Button("Fără decupaj") { state.edit(frame) { $0.crop = CropSettings() } }
            }.controlSize(.small)
        }
    }

    func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.bold())
            content()
        }
    }

    func slider(_ label: String, _ kp: WritableKeyPath<FrameOffsets, Double>, _ range: ClosedRange<Double>, fmt: String = "%+.2f") -> some View {
        SliderRow(label: label, value: Binding(get: { frame.offsets[keyPath: kp] }, set: { v in state.edit(frame) { $0[keyPath: kp] = v } }),
                  range: range, def: 0, fmt: fmt)
    }
}
