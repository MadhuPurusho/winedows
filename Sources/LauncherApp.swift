import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct LauncherApp: App {
    var body: some Scene {
        Window("Wine Translator", id: "launcher") {
            LauncherView()
                .frame(minWidth: 540, minHeight: 470)
        }
        .defaultSize(width: 610, height: 500)
    }
}

struct LauncherView: View {
    @State private var launcher = Launcher()
    @State private var isDropTarget = false
    @State private var isNamingBottle = false
    @State private var newBottleName = ""
    private let accent = Color(red: 0.57, green: 0.26, blue: 0.46)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Image(systemName: "macwindow.badge.plus")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 54, height: 54)
                        .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Wine Translator").font(.title.bold())
                        Text("Run Windows programs on your Mac.").foregroundStyle(.secondary)
                    }
                }

                filePicker

                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 12) {
                        Label("Wine", systemImage: "gearshape")
                            .frame(width: 90, alignment: .leading)
                        Text(launcher.runtime?.name ?? "No Wine runtime found")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(launcher.runtime?.executable.path ?? "Select an installed Wine runtime.")
                        Spacer()
                        if launcher.runtime == nil {
                            Link("Get Wine", destination: URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases")!)
                        }
                        Button("Choose…", action: launcher.chooseRuntime)
                    }
                    Divider()
                    HStack(spacing: 12) {
                        Picker(selection: $launcher.selectedBottle) {
                            if launcher.bottles.isEmpty { Text("No bottles").tag("") }
                            ForEach(launcher.bottles, id: \.self) { Text($0).tag($0) }
                        } label: {
                            Label("Bottle", systemImage: "externaldrive")
                                .frame(width: 90, alignment: .leading)
                        }
                        .help("A bottle holds a Windows drive and settings. Use the same bottle for an installer and its app.")
                        Button("New…") {
                            newBottleName = ""
                            isNamingBottle = true
                        }
                        Button {
                            NSWorkspace.shared.open(launcher.windowsDrive)
                        } label: {
                            Image(systemName: "folder")
                        }
                        .accessibilityLabel("Open C drive")
                        .help("Open C: Drive")
                        .disabled(!launcher.hasWindowsDrive)
                    }
                }
                .padding(14)
                .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
                .disabled(launcher.isRunning)

                HStack(alignment: .center, spacing: 12) {
                    if launcher.isRunning {
                        ProgressView().controlSize(.small).accessibilityLabel("Wine is running")
                    }
                    Text(launcher.status)
                        .font(.callout)
                        .foregroundStyle(launcher.failed ? Color.red : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    if let log = launcher.log {
                        Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([log]) }
                    }
                    Button(action: launcher.run) {
                        Label("Run EXE", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!launcher.canRun)
                }
            }
            .padding(24)
        }
        .tint(accent)
        .alert("New Bottle", isPresented: $isNamingBottle) {
            TextField("Name", text: $newBottleName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { launcher.createBottle(newBottleName) }
        } message: {
            Text("Give this Windows environment a name.")
        }
        .onChange(of: launcher.selectedBottle) { _, name in
            UserDefaults.standard.set(name, forKey: "SelectedBottle")
        }
    }

    private var filePicker: some View {
        HStack(spacing: 14) {
            Image(systemName: launcher.program == nil ? "arrow.down.document" : "doc.fill")
                .font(.system(size: 24))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(launcher.program?.lastPathComponent ?? "Drop a Windows EXE here")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(launcher.program?.deletingLastPathComponent().path ?? "Choose an installer or a standalone program.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("Choose EXE…", action: launcher.chooseProgram)
                .keyboardShortcut("o")
        }
        .padding(18)
        .frame(minHeight: 105)
        .background(accent.opacity(isDropTarget ? 0.18 : 0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(accent.opacity(isDropTarget ? 0.8 : 0.38), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !launcher.isRunning, urls.count == 1, let url = urls.first else { return false }
            return launcher.selectProgram(url)
        } isTargeted: { isDropTarget = $0 }
        .disabled(launcher.isRunning)
    }
}

@MainActor @Observable
final class Launcher {
    private let store = BottleStore()
    private var child: Process?

    var runtime: WineRuntime?
    var program: URL?
    var bottles: [String] = []
    var selectedBottle = ""
    var status = "Choose a Windows EXE to get started."
    var failed = false
    var log: URL?
    var isRunning: Bool { child != nil }
    var canRun: Bool { program != nil && runtime != nil && bottles.contains(selectedBottle) && !isRunning }
    var windowsDrive: URL { store.folder(selectedBottle).appendingPathComponent("Prefix/drive_c", isDirectory: true) }
    var hasWindowsDrive: Bool { !selectedBottle.isEmpty && FileManager.default.fileExists(atPath: windowsDrive.path) }

    init() {
        if let path = UserDefaults.standard.string(forKey: "WineLocation") {
            runtime = WineRuntime.resolve(URL(fileURLWithPath: path))
        }
        runtime = runtime ?? WineRuntime.detect()
        if runtime == nil { status = "Choose a Wine runtime to enable launching." }

        do {
            bottles = try store.list()
            if bottles.isEmpty { bottles = [try store.create("Default")] }
            let previous = UserDefaults.standard.string(forKey: "SelectedBottle") ?? ""
            selectedBottle = bottles.contains(previous) ? previous : bottles[0]
        } catch { showError(error) }
    }

    func chooseProgram() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Windows EXE"
        panel.allowedContentTypes = UTType(filenameExtension: "exe").map { [$0] } ?? []
        if panel.runModal() == .OK, let url = panel.url { _ = selectProgram(url) }
    }

    func selectProgram(_ url: URL) -> Bool {
        guard Self.isEXE(url) else {
            showError(LauncherError.invalidEXE)
            return false
        }
        program = url
        failed = false
        status = runtime == nil ? "Choose a Wine runtime to enable launching." : "Ready to run."
        return true
    }

    func chooseRuntime() {
        let panel = NSOpenPanel()
        panel.title = "Choose Wine"
        panel.message = "Choose a Wine app or an installed wine or wine64 executable."
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let resolved = WineRuntime.resolve(url) else {
            showError(LauncherError.invalidRuntime)
            return
        }
        UserDefaults.standard.set(url.path, forKey: "WineLocation")
        runtime = resolved
        failed = false
        status = program == nil ? "Choose a Windows EXE to get started." : "Ready to run."
    }

    func createBottle(_ name: String) {
        do {
            let created = try store.create(name)
            bottles = try store.list()
            selectedBottle = created
            failed = false
            status = "Bottle “\(created)” created."
        } catch { showError(error) }
    }

    func run() {
        guard canRun, let program, let runtime else { return }
        guard Self.isEXE(program) else {
            self.program = nil
            showError(LauncherError.invalidEXE)
            return
        }
        let bottle = store.folder(selectedBottle)
        let logs = bottle.appendingPathComponent("Logs", isDirectory: true)
        let nextLog = logs.appendingPathComponent("\(Date.now.formatted(.iso8601.year().month().day()))-\(UUID().uuidString).log")
        do {
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            child = try runtime.launch(program, in: bottle, log: nextLog) { [weak self] code, signaled in
                Task { @MainActor in
                    guard let self else { return }
                    self.child = nil
                    self.failed = signaled || code != 0
                    self.status = signaled ? "Wine stopped (signal \(code))." : "Wine exited with code \(code)."
                }
            }
            log = nextLog
            failed = false
            status = "Running \(program.lastPathComponent)…"
        } catch {
            log = FileManager.default.fileExists(atPath: nextLog.path) ? nextLog : nil
            showError(error)
        }
    }

    private static func isEXE(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "exe"
            && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isReadableFile(atPath: url.path)
    }

    private func showError(_ error: Error) {
        failed = true
        status = error.localizedDescription
    }
}
