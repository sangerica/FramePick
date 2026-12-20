import SwiftUI
import AppKit

struct ExportView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @State private var editing: UUID?

    var exportCount: Int {
        state.frames.filter { $0.included && (!state.exportOnlySelection || !state.groupActive || state.multiSelection.contains($0.id)) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export").font(.title2.bold())
            HStack {
                Text("Nume proiect")
                TextField("Proiect", text: $state.projectName).frame(width: 200)
                Spacer()
                Text(state.exportFolder?.path ?? "Alege folderul").font(.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: 300)
                Button("Folder…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                    if p.runModal() == .OK { state.exportFolder = p.url }
                }
            }
            Text("Bifează unul sau mai multe exporturi; fiecare merge în subfolderul lui. Denumire: {proiect} {nr} {clip} {tc} {cadru} {preset}")
                .font(.caption).foregroundColor(.secondary)
            if state.groupActive {
                Picker("Ce export", selection: $state.exportOnlySelection) {
                    Text("Toate pozele bifate (\(state.frames.filter { $0.included }.count))").tag(false)
                    Text("Doar selecția (\(state.groupFrames.filter { $0.included }.count))").tag(true)
                }.pickerStyle(.segmented).frame(width: 420)
            }
            HSplitView {
                List(selection: $editing) {
                    ForEach($state.exportPresets) { $p in
                        HStack {
                            Toggle("", isOn: $p.enabled).labelsHidden().toggleStyle(.checkbox)
                            VStack(alignment: .leading) {
                                Text(p.name)
                                Text(summary(p)).font(.caption2).foregroundColor(.secondary)
                            }
                        }.tag(p.id)
                    }
                }
                .frame(minWidth: 300)
                VStack {
                    if let id = editing, let i = state.exportPresets.firstIndex(where: { $0.id == id }) {
                        PresetEditor(preset: $state.exportPresets[i])
                    } else {
                        Text("Selectează un export ca să-l editezi").foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(minWidth: 360)
            }
            .frame(height: 380)
            HStack {
                Button { var p = ExportPreset(name: "Export nou"); p.subfolder = "Export nou"; state.exportPresets.append(p); editing = p.id } label: { Label("Adaugă", systemImage: "plus") }
                Button { if let e = editing, let i = state.exportPresets.firstIndex(where: { $0.id == e }) { var c = state.exportPresets[i]; c.id = UUID(); c.name += " (copie)"; state.exportPresets.append(c); editing = c.id } } label: { Label("Duplică", systemImage: "doc.on.doc") }.disabled(editing == nil)
                Button { state.exportPresets.removeAll { $0.id == editing }; editing = nil } label: { Label("Șterge", systemImage: "trash") }.disabled(editing == nil)
                Button("Implicite") { state.exportPresets = ExportPreset.defaults }
                Spacer()
                if state.exportPresets.contains(where: { $0.enabled && $0.upscale == .ai }) {
                    Text(AIUpscaler.available ? "AI: ~1–2 min/poză pe Intel, mult mai rapid pe Apple Silicon" : "AI indisponibil")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            if state.exporting || !state.exportLog.isEmpty {
                ProgressView(value: state.exportProgress)
                ScrollView { VStack(alignment: .leading) { ForEach(Array(state.exportLog.suffix(200).enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()) } }.frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 90)
            }
            HStack {
                Text("\(exportCount) poze × \(state.exportPresets.filter { $0.enabled }.count) exporturi")
                    .foregroundColor(.secondary)
                Spacer()
                Button("Închide") { state.persistPresets(); dismiss() }
                if state.exporting {
                    Button("Oprește") { state.exportCancelled = true }
                } else {
                    Button("Exportă") { state.persistPresets(); state.startExport() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 860)
    }

    func summary(_ p: ExportPreset) -> String {
        var s = "\(p.format.label) · \(p.format.supports16 ? "\(p.bitDepth)-bit" : "8-bit") · \(p.colorSpace.label)"
        switch p.sizeMode {
        case .original: s += " · original"
        case .longEdge: s += " · \(p.longEdge) px"
        case .scale: s += " · \(Int(p.scalePct))%"
        }
        if p.crop != .original { s += " · \(p.crop.label)" }
        if p.upscale == .ai { s += " · AI" } else if p.upscale == .lanczos { s += " · Lanczos" }
        return s
    }
}

struct PresetEditor: View {
    @Binding var preset: ExportPreset
    var body: some View {
        Form {
            TextField("Nume", text: $preset.name)
            Picker("Format", selection: $preset.format) { ForEach(ExportFormat.allCases) { Text($0.label).tag($0) } }
            if preset.format.lossy {
                SliderRow(label: "Calitate", value: $preset.quality, range: 0.5...1, def: 0.95)
            }
            if preset.format.supports16 {
                Picker("Adâncime", selection: $preset.bitDepth) { Text("8-bit").tag(8); Text("16-bit").tag(16) }.pickerStyle(.segmented)
            }
            Picker("Spațiu de culoare", selection: $preset.colorSpace) { ForEach(OutputColorSpace.allCases) { Text($0.label).tag($0) } }
            Picker("Decupaj", selection: $preset.crop) { ForEach(CropAspect.allCases) { Text($0.label).tag($0) } }
            Picker("Dimensiune", selection: $preset.sizeMode) { ForEach(SizeMode.allCases) { Text($0.label).tag($0) } }
            if preset.sizeMode == .longEdge {
                TextField("Latura lungă (px)", value: $preset.longEdge, format: .number)
            }
            if preset.sizeMode == .scale {
                SliderRow(label: "Procent", value: $preset.scalePct, range: 25...400, def: 100, fmt: "%.0f%%")
            }
            Picker("Superscale", selection: $preset.upscale) { ForEach(UpscaleMode.allCases) { Text($0.label).tag($0) } }
            if preset.upscale == .ai {
                Picker("Model AI", selection: $preset.aiModel) {
                    Text("Real-ESRGAN x4plus (foto)").tag("realesrgan-x4plus")
                    Text("AnimeVideo v3 (rapid)").tag("realesr-animevideov3-x4")
                }
                Picker("Detaliu AI (intrare)", selection: $preset.aiInput) {
                    Text("Rapid – 960 px").tag(960); Text("Normal – 1280 px").tag(1280); Text("Maxim – 1920 px").tag(1920)
                }
                SliderRow(label: "Textură originală amestecată", value: $preset.aiTexture, range: 0...0.6, def: 0.18)
            }
            SliderRow(label: "Sharpen pentru ieșire", value: $preset.outputSharpen, range: 0...1, def: 0)
            TextField("Subfolder", text: $preset.subfolder)
            TextField("Denumire", text: $preset.naming)
            Toggle("Scrie metadate (clip + timecode)", isOn: $preset.embedMetadata)
        }
        .padding(8)
    }
}
