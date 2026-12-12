import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let appName = "winedows"

@main
struct LauncherApp: App {
    var body: some Scene {
        Window(appName, id: "launcher") {
            LauncherView()
                .frame(minWidth: 790, minHeight: 560)
        }
        .defaultSize(width: 1080, height: 720)
        .windowStyle(.hiddenTitleBar)
    }
}

@MainActor @Observable
final class Launcher {
    private let store = BottleStore()
    private var child: Process?
    private var stopper: Process?
    private var wineInstall: Task<Void, Never>?
    private var interruptedChild = false
    @ObservationIgnored private var progressTask: Task<Void, Never>?

    private(set) var runtime: WineRuntime?
    private(set) var defaultRuntime: WineRuntime?
    private(set) var wineVersions: [WineRuntime] = []
    private var chosenProgram: URL?
    private var selectedSavedPath: String?
    private(set) var settings: BottleSettings?
    private(set) var bottles: [Bottle] = []
    private(set) var selectedBottleID = ""
    var currentBottle: Bottle? { bottles.first { $0.id == selectedBottleID } }
    private(set) var libraryRevision = 0
    var status = "Choose a Windows EXE to get started."
    private(set) var winetricksProgress: String?
    var failed = false
    var log: URL?
    var isInstallingWine: Bool { wineInstall != nil }
    var isRunning: Bool { child != nil || stopper != nil || isInstallingWine }
    var program: URL? {
        chosenProgram ?? (selectedSavedPath ?? settings?.programs.first).map { URL(fileURLWithPath: $0) }
    }
    var canConfigure: Bool { settings != nil && runtime != nil && !isRunning }
    var canRun: Bool { program != nil && canConfigure }
    var canStop: Bool {
        runtime != nil && stopper == nil && !isInstallingWine && !interruptedChild && (child != nil || hasPrefix)
    }
    private var prefix: URL { BottleStore.prefix(in: store.folder(selectedBottleID)) }
    private var hasPrefix: Bool { !selectedBottleID.isEmpty && FileManager.default.fileExists(atPath: prefix.path) }
    var windowsDrive: URL { prefix.appendingPathComponent("drive_c", isDirectory: true) }
    var hasWindowsDrive: Bool { !selectedBottleID.isEmpty && FileManager.default.fileExists(atPath: windowsDrive.path) }

    func refreshLibrary() {
        guard !isRunning else { return }
        do {
            bottles = try store.list()
            if bottles.isEmpty { bottles = [try store.create("Default")] }
            if let currentBottle {
                settings?.displayName = currentBottle.name == currentBottle.id ? nil : currentBottle.name
            } else {
                selectBottle(bottles[0].id)
            }
            libraryRevision += 1
        } catch { showError(error) }
    }

    init() {
        do {
            bottles = try store.list()
            if bottles.isEmpty { bottles = [try store.create("Default")] }
            let previous = UserDefaults.standard.string(forKey: "SelectedBottle") ?? ""
            selectBottle(bottles.contains { $0.id == previous } ? previous : bottles[0].id)
        } catch { showError(error) }
    }

    func chooseProgram() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Windows EXE"
        panel.allowedContentTypes = UTType(filenameExtension: "exe").map { [$0] } ?? []
        if panel.runModal() == .OK, let url = panel.url { _ = selectProgram(url) }
    }

    func selectProgram(_ url: URL) -> Bool {
        guard Self.isReadableFile(url, extensions: ["exe"]) else {
            showError(LauncherError.invalidEXE)
            return false
        }
        chosenProgram = url.standardizedFileURL
        selectedSavedPath = nil
        refreshWineVersions()
        updateReadyStatus()
        return true
    }

    func selectSavedProgram(_ path: String) {
        chosenProgram = nil
        selectedSavedPath = path
        refreshWineVersions()
        updateReadyStatus()
    }

    func forgetProgram(_ path: String) {
        guard updateSettings({ $0.programs.removeAll { $0 == path } }) else { return }
        if chosenProgram?.path == path { chosenProgram = nil }
        if selectedSavedPath == path { selectedSavedPath = nil }
        refreshWineVersions()
        updateReadyStatus()
    }

    func chooseRuntime() {
        let panel = NSOpenPanel()
        panel.title = "Add Wine Version"
        panel.message = "Choose a Wine app or an installed wine or wine64 executable."
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let resolved = WineRuntime.resolve(url) else {
            showError(LauncherError.invalidRuntime)
            return
        }
        saveWineVersion(resolved)
    }

    func installWine() {
        guard settings != nil, !isRunning else { return }
        failed = false
        status = "Installing Wine \(WineInstaller.version) from GitHub…"
        wineInstall = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.wineInstall = nil }
            let install = Task.detached(priority: .utility) { try await WineInstaller.install() }
            do {
                let location = try await withTaskCancellationHandler(operation: {
                    try await install.value
                }, onCancel: { install.cancel() })
                guard let runtime = WineRuntime.resolve(location) else { throw LauncherError.invalidRuntime }
                self.saveWineVersion(runtime)
            } catch {
                if Task.isCancelled {
                    self.status = "Wine installation canceled."
                } else {
                    self.showError(error)
                }
            }
        }
    }

    func cancelWineInstall() {
        wineInstall?.cancel()
    }

    func selectWineVersion(_ path: String?) {
        guard let path else {
            guard updateSettings({ $0.wineLocation = nil }) else { return }
            refreshWineVersions()
            updateReadyStatus()
            return
        }
        guard let version = WineRuntime.resolve(URL(fileURLWithPath: path)) else {
            refreshWineVersions()
            showError(LauncherError.invalidRuntime)
            return
        }
        saveWineVersion(version)
    }

    func wineVersionLabel(_ version: WineRuntime) -> String {
        if wineVersions.filter({ $0.name == version.name }).count == 1 { return version.name }
        return "\(version.name) (\(version.location.deletingLastPathComponent().path))"
    }

    private func saveWineVersion(_ version: WineRuntime) {
        guard updateSettings({ $0.wineLocation = version.id }) else { return }
        let defaults = UserDefaults.standard
        var saved = defaults.stringArray(forKey: "WineVersions") ?? []
        if !saved.contains(version.id) {
            saved.append(version.id)
            defaults.set(saved, forKey: "WineVersions")
        }
        refreshWineVersions()
        updateReadyStatus()
    }

    private func refreshWineVersions() {
        let defaults = UserDefaults.standard
        let installed = WineRuntime.installed()
        defaultRuntime = defaults.string(forKey: "WineLocation")
            .flatMap { WineRuntime.resolve(URL(fileURLWithPath: $0)) } ?? installed.first
        if let path = settings?.wineLocation {
            runtime = WineRuntime.resolve(URL(fileURLWithPath: path))
        } else {
            runtime = defaultRuntime
        }

        let registered = (defaults.stringArray(forKey: "WineVersions") ?? [])
            .compactMap { WineRuntime.resolve(URL(fileURLWithPath: $0)) }
        let programs = (settings?.programs ?? []).map { URL(fileURLWithPath: $0) } + [program].compactMap { $0 }
        let directories = Set(programs.map { $0.deletingLastPathComponent() })
        let nearby = directories.sorted { $0.path < $1.path }.flatMap { directory in
            WineRuntime.bundles(in: directory) + WineRuntime.bundles(in: directory.appendingPathComponent("Wine Runtime"))
        }
        var seen = Set<String>()
        wineVersions = ([runtime, defaultRuntime].compactMap { $0 } + installed + registered + nearby)
            .filter { seen.insert($0.id).inserted }
    }

    func selectBottle(_ id: String) {
        guard !isRunning, bottles.contains(where: { $0.id == id }) else { return }
        selectedBottleID = id
        selectedSavedPath = nil
        log = nil
        UserDefaults.standard.set(id, forKey: "SelectedBottle")
        do {
            settings = try store.load(id)
            refreshWineVersions()
            updateReadyStatus()
        } catch {
            settings = nil
            refreshWineVersions()
            showError(error)
        }
    }

    func suggestBottleName(_ file: URL) -> String {
        let stem = file.deletingPathExtension().lastPathComponent
        let clean = stem.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        var base = clean
        while base.utf8.count > 90 { base.removeLast() }
        if base.isEmpty { base = "Windows App" }
        var name = base
        var number = 2
        while bottles.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    func createBottle(_ name: String, for file: URL?) {
        do {
            let created = try store.create(name)
            bottles = try store.list()
            libraryRevision += 1
            selectBottle(created.id)
            if let file {
                guard updateSettings({ $0.programs = [file.path] }) else { return }
                chosenProgram = nil
                refreshWineVersions()
            }
            status = "Bottle “\(created.name)” created."
        } catch { showError(error) }
    }

    func renameBottle(_ id: String, to name: String) {
        guard !isRunning, let index = bottles.firstIndex(where: { $0.id == id }) else { return }
        do {
            let (bottle, renamedSettings) = try store.rename(id, to: name)
            bottles[index] = bottle
            bottles.sort(by: Bottle.byName)
            if selectedBottleID == id { settings = renamedSettings }
            libraryRevision += 1
            failed = false
            status = "Bottle renamed to “\(bottle.name)”."
        } catch { showError(error) }
    }

    func setSync(_ sync: WineSync) {
        if updateSettings({ $0.sync = sync }) {
            failed = false
            status = "Synchronization saved. Close any Windows programs in this bottle before the next launch."
        }
    }

    func configureWine() {
        start(.configuration, description: "Wine Configuration")
    }

    func addRecipe(_ input: String) -> Bool {
        let recipe = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Requirement.isRecipe(recipe) else {
            showError(LauncherError.invalidRecipe)
            return false
        }
        return addRequirement(Requirement(kind: .winetricks, value: recipe))
    }

    func chooseInstaller() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Dependency Installer"
        panel.allowedContentTypes = ["exe", "msi"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard Self.isReadableFile(url, extensions: ["exe", "msi"]) else {
            showError(LauncherError.invalidInstaller)
            return
        }
        _ = addRequirement(Requirement(kind: .installer, value: url.standardizedFileURL.path))
    }

    private func addRequirement(_ requirement: Requirement) -> Bool {
        guard settings?.requirements.contains(where: { $0.kind == requirement.kind && $0.value == requirement.value }) != true else {
            showError(LauncherError.duplicateRequirement)
            return false
        }
        guard updateSettings({ $0.requirements.append(requirement) }) else { return false }
        failed = false
        status = "Saved \(requirement.name)."
        return true
    }

    func forgetRequirement(_ requirement: Requirement) {
        if updateSettings({ $0.requirements.removeAll { $0.id == requirement.id } }) {
            failed = false
            status = "Removed \(requirement.name) from the list."
        }
    }

    func install(_ requirement: Requirement) {
        let command: WineCommand
        switch requirement.kind {
        case .winetricks:
            command = .winetricks(requirement.value)
        case .installer:
            let url = URL(fileURLWithPath: requirement.value)
            guard Self.isReadableFile(url, extensions: ["exe", "msi"]) else {
                showError(LauncherError.invalidInstaller)
                return
            }
            command = url.pathExtension.lowercased() == "msi" ? .msi(url) : .exe(url)
        }
        start(command, description: requirement.name, requirementID: requirement.id)
    }

    func run() {
        guard canRun, let program else { return }
        guard Self.isReadableFile(program, extensions: ["exe"]) else {
            showError(LauncherError.invalidEXE)
            return
        }
        guard updateSettings({ settings in
            settings.programs.removeAll { $0 == program.path }
            settings.programs.insert(program.path, at: 0)
        }) else { return }
        chosenProgram = nil
        selectedSavedPath = nil
        start(.exe(program), description: program.lastPathComponent)
    }

    func runSavedProgram(_ path: String, in bottle: String) {
        guard !isRunning, bottles.contains(where: { $0.id == bottle }) else { return }
        if selectedBottleID != bottle { selectBottle(bottle) }
        guard settings?.programs.contains(path) == true else { return }
        selectSavedProgram(path)
        run()
    }

    func stopBottle() {
        guard canStop, let runtime else { return }
        let name = currentBottle?.name ?? selectedBottleID
        do {
            if let child { interruptedChild = try WineRuntime.stopJob(child) }
            stopProgress()
            failed = false

            guard hasPrefix else {
                status = "Stopped “\(name)”."
                return
            }
            let stoppedJob = interruptedChild
            stopper = try runtime.stop(store.folder(selectedBottleID)) { [weak self] code, signaled in
                Task { @MainActor in
                    guard let self else { return }
                    self.stopper = nil
                    if !signaled && code == 0 {
                        self.status = "Stopped “\(name)”."
                    } else if !signaled && code == 1 {
                        self.status = stoppedJob ? "Stopped the launcher job for “\(name)”." : "Wine found no running session to stop."
                    } else {
                        self.failed = true
                        self.status = "Wine couldn’t stop “\(name)” (status \(code))."
                    }
                }
            }
            status = "Stopping “\(name)”…"
        } catch { showError(error) }
    }

    private func start(_ command: WineCommand, description: String, requirementID: UUID? = nil) {
        guard canConfigure, let runtime, let sync = settings?.sync else { return }
        let bottle = store.folder(selectedBottleID)
        let logs = bottle.appendingPathComponent("Logs", isDirectory: true)
        let nextLog = logs.appendingPathComponent("\(Date.now.formatted(.iso8601.year().month().day()))-\(UUID().uuidString).log")
        do {
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            child = try runtime.launch(command, in: bottle, sync: sync, log: nextLog) { [weak self] code, signaled in
                Task { @MainActor in
                    guard let self else { return }
                    self.child = nil
                    self.libraryRevision += 1
                    let interrupted = self.interruptedChild
                    self.interruptedChild = false
                    self.stopProgress()
                    let failed = signaled || code != 0
                    if let requirementID {
                        let result: Requirement.Result = interrupted ? .stopped : failed ? .failed : .finished
                        guard self.saveResult(for: requirementID, result: result) else { return }
                    }
                    guard !interrupted, self.stopper == nil else { return }
                    self.failed = failed
                    self.status = signaled ? "\(description) stopped (signal \(code))." : "\(description) exited with code \(code)."
                }
            }
            log = nextLog
            failed = false
            status = "Running \(description)…"
            if case .winetricks(let recipe) = command {
                trackWinetricks(log: nextLog, wine: runtime.executable, recipe: recipe)
            }
        } catch {
            log = FileManager.default.fileExists(atPath: nextLog.path) ? nextLog : nil
            if let requirementID, !saveResult(for: requirementID, result: .failed) { return }
            showError(error)
        }
    }

    private func stopProgress() {
        progressTask?.cancel()
        progressTask = nil
        winetricksProgress = nil
    }

    private func trackWinetricks(log: URL, wine: URL, recipe: String) {
        progressTask = Task { @MainActor [weak self] in
            guard let reader = try? FileHandle(forReadingFrom: log) else { return }
            defer { try? reader.close() }
            var progress = WinetricksProgress(wine: wine, recipe: recipe)
            while !Task.isCancelled {
                if let data = try? reader.read(upToCount: 64 * 1024), !data.isEmpty {
                    progress.append(data)
                    self?.winetricksProgress = progress.message
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func saveResult(for id: UUID, result: Requirement.Result) -> Bool {
        updateSettings { settings in
            if let index = settings.requirements.firstIndex(where: { $0.id == id }) {
                settings.requirements[index].result = result
            }
        }
    }

    private func updateSettings(_ change: (inout BottleSettings) -> Void) -> Bool {
        guard var copy = settings, child == nil else { return false }
        change(&copy)
        do {
            let programsChanged = settings?.programs != copy.programs
            try store.save(copy, in: selectedBottleID)
            settings = copy
            if programsChanged { libraryRevision += 1 }
            return true
        } catch {
            showError(error)
            return false
        }
    }

    private static func isReadableFile(_ url: URL, extensions: [String]) -> Bool {
        url.isFileURL && extensions.contains(url.pathExtension.lowercased())
            && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isReadableFile(atPath: url.path)
    }

    private func updateReadyStatus() {
        failed = false
        if let program, !Self.isReadableFile(program, extensions: ["exe"]) {
            showError(LauncherError.invalidEXE)
        } else if runtime == nil {
            if settings?.wineLocation != nil {
                failed = true
                status = "The saved Wine version is unavailable. Choose another version."
            } else {
                status = "Use Add Wine to install or select a runtime."
            }
        } else {
            status = program == nil ? "Choose a Windows EXE to get started." : "Ready to run."
        }
    }

    private func showError(_ error: Error) {
        failed = true
        status = error.localizedDescription
    }
}
