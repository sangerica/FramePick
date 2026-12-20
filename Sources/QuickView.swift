import SwiftUI
import AppKit

/// "Mod rapid": one window, one big button. Analyse → pick the sharpest photos → style → export.
struct QuickView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    @AppStorage("quickCount") private var count = 50
    @AppStorage("quickStyle") private var styleName = "Model Crăciun"

    var styles: [LookSettings] { LookPreset.builtIn.map { $0.look } + state.userStyles }
    var chosenStyle: LookSettings { styles.first { $0.name == styleName } ?? LookPreset.builtIn[0].look }
    var usedClips: [Clip] { state.clips.filter { $0.use } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "bolt.fill").foregroundColor(.yellow)
                Text("Mod rapid").font(.title2.bold())
                Spacer()
                Text("Un singur buton: aleg, colorez și export").foregroundColor(.secondary)
            }

            if state.quickRunning || state.quickStep == .done || state.quickStep == .failed {
                progress
            } else {
                settings
            }

            HStack {
                if state.quickRunning {
                    Button("Oprește") { state.stopQuick() }
                    Spacer()
                    Text("Poți lăsa calculatorul să lucreze.").font(.caption).foregroundColor(.secondary)
                } else if state.quickStep == .done {
                    Button("Deschide folderul") { if let u = state.exportFolder { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                    Button("Vezi pozele / retușează") { state.quickStep = .idle; state.mode = .grid; dismiss() }
                    Spacer()
                    Button("Închide") { state.quickStep = .idle; dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Renunță") { state.quickStep = .idle; dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button { state.runQuick(count: count, style: chosenStyle) } label: {
                        Label(state.quickStep == .failed ? "Încearcă din nou" : "Fă-mi pozele", systemImage: "bolt.fill")
                            .font(.headline).padding(.horizontal, 14).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(usedClips.isEmpty || state.exportFolder == nil || !state.exportPresets.contains { $0.enabled })
                }
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    var settings: some View {
        Form {
            Section {
                LabeledContent("Clipuri") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(usedClips.isEmpty ? "Niciun clip bifat" : "\(usedClips.count) bifate · \(minutes(usedClips.reduce(0) { $0 + $1.selectedDuration })) video")
                            .foregroundColor(usedClips.isEmpty ? .red : .primary)
                        if !usedClips.isEmpty, state.analysisWorkSeconds > 0 {
                            Text("de analizat: \(minutes(state.analysisWorkSeconds)) (restul e deja analizat)").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Stepper(value: $count, in: 5...500, step: 5) { LabeledContent("Câte poze", value: "\(count)") }
                Picker("Stil", selection: $styleName) {
                    ForEach(styles, id: \.name) { Text($0.name).tag($0.name) }
                }
                LabeledContent("Folder") {
                    HStack {
                        Text(state.exportFolder?.lastPathComponent ?? "neales").foregroundColor(state.exportFolder == nil ? .red : .primary)
                        Button("Alege…") {
                            let p = NSOpenPanel()
                            p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                            if p.runModal() == .OK { state.exportFolder = p.url }
                        }
                    }
                }
                LabeledContent("Formate") {
                    Menu(state.exportPresets.filter { $0.enabled }.map { $0.name }.joined(separator: ", ").ifEmpty("niciunul")) {
                        ForEach($state.exportPresets) { $p in Toggle(p.name, isOn: $p.enabled) }
                    }.frame(maxWidth: 260)
                }
            }
            if !state.frames.isEmpty {
                Section {
                    Label("Înlocuiește cele \(state.frames.count) poze alese acum (și retușurile lor). Salvează proiectul înainte dacă vrei să le păstrezi.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            Section {
                Text("Ce face: analizează doar bucățile bifate, alege cele mai clare cadre (fără blur, din tot evenimentul), corectează automat expunerea, albul și pielea, pune stilul și exportă. Poți retușa orice poză după, apoi exporți din nou.")
                    .font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }

    var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            step("Analizez clipurile", .analysing)
            step("Aleg cele mai clare poze", .selecting)
            step("Corectez expunerea, albul și pielea", .preparing)
            step("Export", .exporting)
            if state.quickStep == .analysing || state.quickStep == .preparing {
                ProgressView().progressViewStyle(.linear)
            } else if state.quickStep == .exporting {
                ProgressView(value: state.exportProgress)
            }
            Text(state.quickMessage)
                .foregroundColor(state.quickStep == .failed ? .red : (state.quickStep == .done ? .green : .secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.1)))
    }

    func step(_ title: String, _ s: AppState.QuickStep) -> some View {
        let cur = state.quickStep
        let finished = cur == .done || (cur.rawValue > s.rawValue && cur != .failed)
        let active = cur == s
        return HStack(spacing: 8) {
            Image(systemName: finished ? "checkmark.circle.fill" : (active ? "circle.dotted" : "circle"))
                .foregroundColor(finished ? .green : (active ? .accentColor : .secondary))
            Text(title).fontWeight(active ? .semibold : .regular).foregroundColor(finished || active ? .primary : .secondary)
        }
    }

    func minutes(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

private extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
