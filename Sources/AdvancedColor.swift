import SwiftUI
import AppKit

/// Deep colour grading for one photo, kept out of the way until it is opened.
/// Everything here is added on top of the chosen style, can be undone, and can be saved as a new style.
struct AdvancedColorSection: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    @AppStorage("advancedOpen") private var open = false
    @AppStorage("advancedTab") private var tab = "roti"
    @State private var askName = false
    @State private var styleName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation { open.toggle() } } label: {
                HStack {
                    Text("Culoare avansată").font(.subheadline.bold())
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !open {
                Text("Roți de culoare, fiecare culoare în parte, curbă și ton de piele.").font(.caption2).foregroundColor(.secondary)
            } else {
                Picker("", selection: $tab) {
                    Text("Roți").tag("roti")
                    Text("Culori").tag("culori")
                    Text("Curbă").tag("curba")
                    Text("Piele").tag("piele")
                }.pickerStyle(.segmented).labelsHidden()
                switch tab {
                case "culori": ColoursTab(frame: frame)
                case "curba": CurveTab(frame: frame)
                case "piele": SkinTab(frame: frame)
                default: WheelsTab(frame: frame)
                }
                Button { styleName = ""; askName = true } label: {
                    Label("Salvează ca stil…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .help("Culorile acestei poze devin un stil nou, pus pe toate pozele și păstrat pentru proiectele viitoare")
            }
        }
        .alert("Numele stilului", isPresented: $askName) {
            TextField("ex. Crăciun WIN", text: $styleName)
            Button("Salvează") { state.saveStyle(from: frame, name: styleName) }
            Button("Renunță", role: .cancel) {}
        } message: { Text("Stilul se pune pe toate pozele. Îl găsești apoi la „Stil”, sus.") }
    }
}

/// Binding to one setting of the photo, going through `edit` so every change can be undone.
func offsetBinding<T>(_ state: AppState, _ f: SelectedFrame, _ kp: WritableKeyPath<FrameOffsets, T>) -> Binding<T> {
    Binding(get: { f.offsets[keyPath: kp] }, set: { v in state.edit(f) { $0[keyPath: kp] = v } })
}

// MARK: - Wheels

struct WheelsTab: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                WheelControl(title: "Umbre", value: offsetBinding(state, frame, \.wheels.shadows))
                WheelControl(title: "Tonuri medii", value: offsetBinding(state, frame, \.wheels.mids))
                WheelControl(title: "Lumini", value: offsetBinding(state, frame, \.wheels.highs))
            }
            HStack(alignment: .top, spacing: 8) {
                WheelControl(title: "Global", value: offsetBinding(state, frame, \.wheels.global))
                VStack(alignment: .leading, spacing: 6) {
                    SliderRow(label: "Echilibru (umbre ↔ lumini)", value: offsetBinding(state, frame, \.wheels.balance), range: -1...1, def: 0, fmt: "%+.2f")
                    Text("Trage punctul spre o culoare ca s-o adaugi în zona aceea. Dublu-click pe roată o golește.")
                        .font(.caption2).foregroundColor(.secondary)
                    Button("Golește roțile") { state.edit(frame) { $0.wheels = ColorWheels() } }.controlSize(.small)
                }
            }
        }
    }
}

/// A colour wheel: direction = which colour, distance from centre = how much. Brightness slider underneath.
struct WheelControl: View {
    let title: String
    @Binding var value: WheelValue
    var size: CGFloat = 84

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption)
            ZStack {
                Circle().fill(AngularGradient(gradient: Gradient(colors: WheelControl.ring), center: .center))
                Circle().fill(RadialGradient(colors: [Color(white: 0.55), Color(white: 0.55).opacity(0)], center: .center, startRadius: 0, endRadius: size / 2))
                Circle().stroke(Color.black.opacity(0.4))
                Path { p in p.move(to: CGPoint(x: size / 2 - 4, y: size / 2)); p.addLine(to: CGPoint(x: size / 2 + 4, y: size / 2))
                    p.move(to: CGPoint(x: size / 2, y: size / 2 - 4)); p.addLine(to: CGPoint(x: size / 2, y: size / 2 + 4)) }
                    .stroke(Color.black.opacity(0.5))
                Circle().fill(Color.white).frame(width: 12, height: 12).overlay(Circle().stroke(Color.black.opacity(0.6)))
                    .position(dot)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in set(g.location) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value.sat = 0 })
            .help("Dublu-click: golește")
            Slider(value: $value.lum, in: -1...1).controlSize(.mini).frame(width: size)
                .help("Mai întunecat ↔ mai luminos")
            Text(value.sat > 0.005 ? String(format: "%.0f%%", value.sat * 100) : "—").font(.caption2.monospacedDigit()).foregroundColor(.secondary)
        }
    }

    // OkLab hue h is drawn counter-clockwise from the right, like a vectorscope.
    var dot: CGPoint {
        let r = Double(size / 2 - 6) * value.sat, a = value.hue * .pi / 180
        return CGPoint(x: Double(size / 2) + r * cos(a), y: Double(size / 2) - r * sin(a))
    }

    func set(_ p: CGPoint) {
        let dx = Double(p.x - size / 2), dy = Double(size / 2 - p.y)
        let r = (dx * dx + dy * dy).squareRoot() / Double(size / 2 - 6)
        var h = atan2(dy, dx) * 180 / .pi
        if h < 0 { h += 360 }
        value.hue = h
        value.sat = min(r, 1)
    }

    /// Colours around the ring, clockwise from the right (screen angle θ ↔ hue −θ).
    static let ring: [Color] = (0...12).map { k in
        let h = -Double(k) * 30 * .pi / 180
        let c = CM.oklabToLinear(V3(0.75, 0.13 * cos(h), 0.13 * sin(h)))
        return Color(red: CM.srgbEncode(max(c.x, 0)), green: CM.srgbEncode(max(c.y, 0)), blue: CM.srgbEncode(max(c.z, 0)))
    }
}

func bandColour(_ i: Int) -> Color {
    let h = hslBandCenters[i] * .pi / 180
    let c = CM.oklabToLinear(V3(0.72, 0.14 * cos(h), 0.14 * sin(h)))
    return Color(red: CM.srgbEncode(max(c.x, 0)), green: CM.srgbEncode(max(c.y, 0)), blue: CM.srgbEncode(max(c.z, 0)))
}

// MARK: - Individual colours (HSL)

struct ColoursTab: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    var body: some View {
        let i = state.selectedBand
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(0..<8, id: \.self) { k in
                    Circle().fill(bandColour(k)).frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.white, lineWidth: k == i ? 2.5 : 0))
                        .overlay(alignment: .topTrailing) {
                            if frame.offsets.hsl[k] != HSLBand() { Circle().fill(Color.white).frame(width: 6, height: 6) }
                        }
                        .onTapGesture { state.selectedBand = k }
                        .help(hslBandNames[k])
                }
            }
            Button { state.pickingColour.toggle(); state.pickingWhite = false } label: {
                Label(state.pickingColour ? "Click pe poză…" : "Alege culoarea direct de pe poză", systemImage: "scope")
            }.controlSize(.small)
            Text(hslBandNames[i]).font(.caption.bold())
            SliderRow(label: "Nuanță", value: offsetBinding(state, frame, \.hsl[i].hue), range: -30...30, def: 0, fmt: "%+.0f°")
            SliderRow(label: "Saturație", value: offsetBinding(state, frame, \.hsl[i].sat), range: -1...1, def: 0, fmt: "%+.2f")
            SliderRow(label: "Luminozitate", value: offsetBinding(state, frame, \.hsl[i].lum), range: -1...1, def: 0, fmt: "%+.2f")
            HStack {
                Text("Pielea e protejată automat.").font(.caption2).foregroundColor(.secondary)
                Spacer()
                Button("Golește culorile") { state.edit(frame) { $0.hsl = Array(repeating: HSLBand(), count: 8) } }.controlSize(.small)
            }
        }
    }
}

// MARK: - Curve

struct CurveTab: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    @State private var channel = 0

    var kp: WritableKeyPath<FrameOffsets, [CurvePoint]> {
        [\FrameOffsets.curve.master, \FrameOffsets.curve.red, \FrameOffsets.curve.green, \FrameOffsets.curve.blue][channel]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $channel) {
                    Text("Lumină").tag(0); Text("Roșu").tag(1); Text("Verde").tag(2); Text("Albastru").tag(3)
                }.pickerStyle(.segmented).labelsHidden()
            }
            CurveEditor(points: offsetBinding(state, frame, kp), colour: [Color.white, .red, .green, .blue][channel])
                .frame(height: 200)
            HStack {
                Menu("Forme gata făcute") {
                    ForEach(ToneCurve.presets.indices, id: \.self) { k in
                        Button(ToneCurve.presets[k].0) { state.edit(frame) { $0[keyPath: kp] = ToneCurve.presets[k].1 } }
                    }
                }.frame(width: 150)
                Spacer()
                Button("Golește") { state.edit(frame) { $0.curve = ToneCurve() } }.controlSize(.small)
            }
            Text("Click pe linie adaugă un punct, tragi de el ca să-l muți, îl tragi afară din pătrat ca să-l ștergi.")
                .font(.caption2).foregroundColor(.secondary)
        }
    }
}

struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    let colour: Color
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let table = ToneCurve.table(points, size: 128)
            ZStack {
                Rectangle().fill(Color(white: 0.1))
                Path { p in
                    for k in 1...3 {
                        let x = w * CGFloat(k) / 4, y = h * CGFloat(k) / 4
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    }
                }.stroke(Color.white.opacity(0.08))
                Path { p in p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: 0)) }
                    .stroke(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { p in
                    for (k, v) in table.enumerated() {
                        let pt = CGPoint(x: w * CGFloat(k) / CGFloat(table.count - 1), y: h * (1 - CGFloat(v)))
                        if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }.stroke(colour, lineWidth: 2)
                ForEach(points.indices, id: \.self) { i in
                    Circle().fill(colour).frame(width: 10, height: 10)
                        .position(x: w * CGFloat(points[i].x), y: h * (1 - CGFloat(points[i].y)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in drag(g.location, w, h) }
                .onEnded { g in end(g.location, w, h) })
        }
        .cornerRadius(4)
    }

    func drag(_ loc: CGPoint, _ w: CGFloat, _ h: CGFloat) {
        let x = Double(loc.x / w), y = Double(1 - loc.y / h)
        var pts = points
        if dragging == nil {
            // grab the nearest point, or add a new one on the spot
            if let near = pts.indices.min(by: { dist(pts[$0], loc, w, h) < dist(pts[$1], loc, w, h) }), dist(pts[near], loc, w, h) < 14 {
                dragging = near
            } else {
                let nx = min(max(x, 0.01), 0.99)
                pts.append(CurvePoint(x: nx, y: CurveTables.look(ToneCurve.table(pts, size: 256), nx)))
                pts.sort { $0.x < $1.x }
                dragging = pts.firstIndex { $0.x == nx }
            }
        }
        guard let i = dragging, i < pts.count else { return }
        let lo = i == 0 ? 0 : pts[i - 1].x + 0.01, hi = i == pts.count - 1 ? 1 : pts[i + 1].x - 0.01
        let endPoint = i == 0 || i == pts.count - 1
        pts[i] = CurvePoint(x: endPoint ? pts[i].x : min(max(x, lo), hi), y: min(max(y, 0), 1))
        points = pts
    }

    func end(_ loc: CGPoint, _ w: CGFloat, _ h: CGFloat) {
        defer { dragging = nil }
        guard let i = dragging, i > 0, i < points.count - 1 else { return }
        // dragged out of the square: remove the point
        if loc.y < -20 || loc.y > h + 20 || loc.x < -20 || loc.x > w + 20 { var p = points; p.remove(at: i); points = p }
    }

    func dist(_ p: CurvePoint, _ loc: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGFloat {
        hypot(CGFloat(p.x) * w - loc.x, (1 - CGFloat(p.y)) * h - loc.y)
    }
}

// MARK: - Skin

struct SkinTab: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SliderRow(label: "Nuanță piele (mai galben ↔ mai roz)", value: offsetBinding(state, frame, \.skinHue), range: -15...15, def: 0, fmt: "%+.1f°")
            SliderRow(label: "Saturație piele", value: offsetBinding(state, frame, \.skinSat), range: -0.5...0.5, def: 0, fmt: "%+.2f")
            SliderRow(label: "Luminozitate piele", value: offsetBinding(state, frame, \.skinLum), range: -0.6...0.6, def: 0, fmt: "%+.2f")
            SkinReadout(frame: frame)
            Text("Vectorscopul din fila Culoare arată linia pielii: pielea bună stă pe ea.").font(.caption2).foregroundColor(.secondary)
        }
    }
}
