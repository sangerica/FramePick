import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct FramePickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("FramePick") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 1200, minHeight: 760)
                .onAppear { state.loadSavedPresets() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in state.autosave() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Adaugă clipuri…") { openClips() }.keyboardShortcut("i")
                Button("Deschide proiect…") { state.openProject() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Anulează") { if let f = state.selectedFrame { state.undo(f) } }.keyboardShortcut("z")
                Button("Refă") { if let f = state.selectedFrame { state.redo(f) } }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Salvează proiect") { state.saveProject() }.keyboardShortcut("s")
                Button("Salvează proiect ca…") { state.saveProject(saveAs: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Exportă…") { state.showExport = true }.keyboardShortcut("e")
                Button("Mod rapid – fă-mi pozele…") { state.showQuick = true }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }

    func openClips() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .folder]
        if p.runModal() == .OK { state.addClips(expandFolders(p.urls)) }
    }
}

func expandFolders(_ urls: [URL]) -> [URL] {
    var out: [URL] = []
    for u in urls {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
            let items = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
            out += items.filter { !$0.lastPathComponent.hasPrefix(".") }
        } else { out.append(u) }
    }
    return out
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
