import SwiftUI
import AppKit

struct InspectorView: View {
    @EnvironmentObject var state: AppState
    @State private var openBasic = true
    @State private var openSkin = true
    @State private var openAuto = true
    @State private var openHSL = false
    @State private var openGrade = false
    @State private var openRef = true
    @State private var openDetail = true
    @State private var openCM = true
    @State private var openPhoto = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Culoare").font(.headline)
                Spacer()
                Menu("Preseturi") {
                    Button("Model Crăciun (ca pozele model)") { state.look = LookSettings.christmasModel }
                    Button("Neutru (doar corecții automate)") { state.look = LookSettings.neutral }
                    Divider()
                    Button("Salvează look…") { state.saveLook() }
                    Button("Încarcă look…") { state.openLook() }
                }.frame(width: 110)
            }.padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ScopesView().frame(height: 170)
                    section("Poza selectată", $openPhoto) {
                        Text("Luminozitate, culoare, fețe și decupaj pentru o singură poză se fac în Editare.").font(.caption2).foregroundColor(.secondary)
                        Button { state.mode = .editor } label: { Label("Editează poza", systemImage: "slider.horizontal.3") }
                            .disabled(state.selectedFrame == nil)
                    }
                    section("Spațiu de culoare", $openCM) { colorManagement }
                    section("Ton piele", $openSkin) { skin }
                    section("Automat", $openAuto) { auto }
                    section("Bază", $openBasic) { basic }
                    section("Potrivire după pozele model", $openRef) { reference }
                    section("HSL (nuanță / saturație / luminozitate)", $openHSL) { hsl }
                    section("Color grading", $openGrade) { grading }
                    section("Detaliu și efecte", $openDetail) { detail }
                }
                .padding(10)
            }
        }
    }

    func section<C: View>(_ title: String, _ open: Binding<Bool>, @ViewBuilder _ content: () -> C) -> some View {
        let body = content()
        return DisclosureGroup(isExpanded: open) {
            VStack(alignment: .leading, spacing: 6) { body }.padding(.top, 4)
        } label: { Text(title).font(.subheadline.bold()) }
    }

    var colorManagement: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Intrare (video)", selection: $state.look.input) {
                ForEach(InputColorSpace.allCases) { Text($0.label).tag($0) }
            }
            Picker("Ieșire implicită", selection: $state.look.output) {
                ForEach(OutputColorSpace.allCases) { Text($0.label).tag($0) }
            }
            Button("Aplică ieșirea la exporturile bifate") {
                for i in state.exportPresets.indices where state.exportPresets[i].enabled { state.exportPresets[i].colorSpace = state.look.output }
                state.persistPresets()
            }.controlSize(.small)
            Text("Procesare: liniar Rec.709 / D65, culori în OkLab. Fiecare preset de export își alege spațiul de ieșire.")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    var skin: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Detectează fețele și corectează pielea automat", isOn: $state.look.autoSkin)
            if let f = state.selectedFrame {
                SkinReadout(frame: f)
            }
            SliderRow(label: "Nuanță țintă piele (°)", value: $state.look.skinTargetHue, range: 30...80, def: 55, fmt: "%.0f")
            SliderRow(label: "Aliniere spre țintă", value: $state.look.skinAlign, range: 0...1, def: 0.5)
            SliderRow(label: "Nuanță piele (manual)", value: $state.look.skinHueShift, range: -20...20, def: 0, fmt: "%.1f")
            SliderRow(label: "Saturație piele", value: $state.look.skinSat, range: -0.6...0.6, def: 0)
            SliderRow(label: "Luminozitate piele", value: $state.look.skinLum, range: -1...1, def: 0)
            SliderRow(label: "Protejează pielea de efecte", value: $state.look.skinProtect, range: 0...1, def: 0.7)
            SliderRow(label: "Lățime mască piele (°)", value: $state.look.skinWidth, range: 10...50, def: 28, fmt: "%.0f")
            Toggle("Expunere după fețe", isOn: $state.look.autoFaceExposure)
            SliderRow(label: "Luminozitate țintă fețe", value: $state.look.faceTargetL, range: 0.5...0.85, def: 0.68)
        }
    }

    var auto: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Balans de alb automat", isOn: $state.look.autoWB)
            SliderRow(label: "Păstrează căldura luminii", value: $state.look.keepWarmth, range: 0...1, def: 0.3)
            Toggle("Expunere automată", isOn: $state.look.autoExposure)
            SliderRow(label: "Luminozitate țintă", value: $state.look.autoBrightnessTarget, range: 0.25...0.6, def: 0.42)
            Toggle("Auto levels (negru / alb)", isOn: $state.look.autoLevels)
            SliderRow(label: "Putere levels", value: $state.look.autoLevelsStrength, range: 0...1, def: 0.8)
            Toggle("Contrast automat", isOn: $state.look.autoContrast)
            Toggle("Auto color (levels pe fiecare canal)", isOn: $state.look.autoColor)
            if state.look.autoColor {
                SliderRow(label: "Putere auto color", value: $state.look.autoColorStrength, range: 0...1, def: 0.5)
            }
        }
    }

    var basic: some View {
        VStack(alignment: .leading, spacing: 6) {
            SliderRow(label: "Temperatură (K)", value: $state.look.temperature, range: 3000...11000, def: 6500, fmt: "%.0f")
            SliderRow(label: "Tentă (verde ↔ magenta)", value: $state.look.tint, range: -100...100, def: 0, fmt: "%.0f")
            SliderRow(label: "Expunere (EV)", value: $state.look.exposure, range: -3...3, def: 0)
            SliderRow(label: "Contrast", value: $state.look.contrast, range: -1...1, def: 0)
            SliderRow(label: "Lumini", value: $state.look.highlights, range: -1...1, def: 0)
            SliderRow(label: "Umbre", value: $state.look.shadows, range: -1...1, def: 0)
            SliderRow(label: "Alb", value: $state.look.whites, range: -1...1, def: 0)
            SliderRow(label: "Negru", value: $state.look.blacks, range: -1...1, def: 0)
            SliderRow(label: "Vibrance", value: $state.look.vibrance, range: -1...1, def: 0)
            SliderRow(label: "Saturație", value: $state.look.saturation, range: -1...1, def: 0)
        }
    }

    var reference: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(Array(state.refImages.enumerated()), id: \.offset) { _, img in
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 54).cornerRadius(3)
                    }
                }
            }
            SliderRow(label: "Putere potrivire", value: $state.look.refStrength, range: 0...1, def: 0.3)
            HStack {
                Button("Alege poze model…") { state.chooseReferences() }
                Button("Model implicit") { state.look.refPaths = [] }
            }.controlSize(.small)
        }
    }

    var hsl: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<8, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Circle().fill(Color(hue: bandSwatch(i), saturation: 0.8, brightness: 0.9)).frame(width: 10, height: 10)
                        Text(hslBandNames[i]).font(.caption.bold())
                    }
                    SliderRow(label: "Nuanță", value: $state.look.hsl[i].hue, range: -30...30, def: 0, fmt: "%.0f")
                    SliderRow(label: "Saturație", value: $state.look.hsl[i].sat, range: -1...1, def: 0)
                    SliderRow(label: "Luminozitate", value: $state.look.hsl[i].lum, range: -1...1, def: 0)
                }
            }
        }
    }

    func bandSwatch(_ i: Int) -> Double { [0.0, 0.08, 0.15, 0.33, 0.5, 0.62, 0.75, 0.88][i] }

    var grading: some View {
        VStack(alignment: .leading, spacing: 6) {
            GradeRow(title: "Umbre", hue: $state.look.shadowHue, sat: $state.look.shadowSat)
            GradeRow(title: "Tonuri medii", hue: $state.look.midHue, sat: $state.look.midSat)
            GradeRow(title: "Lumini", hue: $state.look.highHue, sat: $state.look.highSat)
            SliderRow(label: "Echilibru", value: $state.look.gradeBalance, range: -1...1, def: 0)
        }
    }

    var detail: some View {
        VStack(alignment: .leading, spacing: 6) {
            SliderRow(label: "Reducere zgomot", value: $state.look.noiseReduction, range: 0...1, def: 0)
            SliderRow(label: "Claritate", value: $state.look.clarity, range: -1...1, def: 0)
            SliderRow(label: "Sharpen", value: $state.look.sharpen, range: 0...1.5, def: 0)
            SliderRow(label: "Strălucire luminițe (glow)", value: $state.look.glow, range: 0...1, def: 0)
            SliderRow(label: "Prag glow", value: $state.look.glowThreshold, range: 0.5...0.95, def: 0.78)
            SliderRow(label: "Vignetă", value: $state.look.vignette, range: 0...1, def: 0)
        }
    }
}

struct GradeRow: View {
    let title: String
    @Binding var hue: Double
    @Binding var sat: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(Color(hue: oklabHueToDisplay(hue), saturation: 0.3 + sat * 0.7, brightness: 0.9)).frame(width: 14, height: 14)
                Text(title).font(.caption.bold())
            }
            SliderRow(label: "Nuanță (°)", value: $hue, range: 0...360, def: 60, fmt: "%.0f")
            SliderRow(label: "Intensitate", value: $sat, range: 0...1, def: 0)
        }
    }
    func oklabHueToDisplay(_ h: Double) -> Double {
        // approximate: OkLCh hue → HSB hue
        let lab = V3(0.7, 0.1 * cos(h * .pi / 180), 0.1 * sin(h * .pi / 180))
        let c = CM.oklabToLinear(lab)
        let rgb = NSColor(srgbRed: CM.srgbEncode(max(c.x, 0)), green: CM.srgbEncode(max(c.y, 0)), blue: CM.srgbEncode(max(c.z, 0)), alpha: 1)
        return Double(rgb.hueComponent)
    }
}

struct SkinReadout: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var frame: SelectedFrame
    var body: some View {
        HStack {
            if let h = frame.stats?.skinHue {
                let target = state.look.skinTargetHue
                let after = h + angleDiff(target, h) * state.look.skinAlign + state.look.skinHueShift
                Text(String(format: "Piele măsurată: %.0f° → după corecție: %.0f° (țintă %.0f°)", h, after, target))
                    .font(.caption2)
                    .foregroundColor(abs(angleDiff(after, target)) < 6 ? .green : .orange)
            } else {
                Text("Nicio piele/față detectată în poza selectată").font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - Scopes: vectorscope with skin-tone line + luma histogram

struct ScopesView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(spacing: 8) {
            Vectorscope(image: state.scopeImage).aspectRatio(1, contentMode: .fit)
            Histogram(image: state.scopeImage)
        }
    }
}

struct Vectorscope: View {
    let image: CGImage?
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.black))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.gray.opacity(0.5)))
            // skin tone line (≈123° in Cb/Cr plane)
            var line = Path()
            let a = 123.0 * Double.pi / 180
            line.move(to: c)
            line.addLine(to: CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y - r * CGFloat(sin(a))))
            ctx.stroke(line, with: .color(.orange.opacity(0.8)), lineWidth: 1)
            guard let img = image, let px = img.pixels(maxSide: 160) else { return }
            for i in Swift.stride(from: 0, to: px.w * px.h, by: 1) {
                let v = px.rgb(i)
                let y = 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
                let cb = (v.z - y) / 1.8556, cr = (v.x - y) / 1.5748
                let p = CGPoint(x: c.x + CGFloat(cb) * r * 1.8, y: c.y - CGFloat(cr) * r * 1.8)
                ctx.fill(Path(CGRect(x: p.x, y: p.y, width: 1.2, height: 1.2)),
                         with: .color(Color(red: v.x, green: v.y, blue: v.z).opacity(0.55)))
            }
            for (name, rgb) in [("R", V3(1, 0, 0)), ("G", V3(0, 1, 0)), ("B", V3(0, 0, 1)), ("Yl", V3(1, 1, 0)), ("Cy", V3(0, 1, 1)), ("Mg", V3(1, 0, 1))] {
                let y = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
                let cb = (rgb.z - y) / 1.8556, cr = (rgb.x - y) / 1.5748
                let p = CGPoint(x: c.x + CGFloat(cb) * r * 1.8 * 0.75, y: c.y - CGFloat(cr) * r * 1.8 * 0.75)
                ctx.draw(Text(name).font(.system(size: 8)).foregroundColor(.gray), at: p)
            }
        }
        .help("Vectorscop: linia portocalie e linia tonului de piele — pielea bună stă pe ea")
    }
}

struct Histogram: View {
    let image: CGImage?
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            guard let img = image, let px = img.pixels(maxSide: 200) else { return }
            var hr = [Double](repeating: 0, count: 64), hg = hr, hb = hr
            for i in 0..<(px.w * px.h) {
                let o = i * 4
                hr[Int(px.data[o]) / 4] += 1; hg[Int(px.data[o + 1]) / 4] += 1; hb[Int(px.data[o + 2]) / 4] += 1
            }
            let mx = max(hr.max()!, hg.max()!, hb.max()!, 1)
            for (h, col) in [(hr, Color.red), (hg, Color.green), (hb, Color.blue)] {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for k in 0..<64 {
                    p.addLine(to: CGPoint(x: size.width * CGFloat(k) / 63, y: size.height * (1 - CGFloat(sqrt(h[k] / mx)))))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                ctx.fill(p, with: .color(col.opacity(0.35)))
            }
        }
        .cornerRadius(4)
    }
}
