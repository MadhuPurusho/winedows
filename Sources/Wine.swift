import Darwin
import Foundation

struct WineRuntime: Identifiable {
    let location: URL
    let executable: URL
    let name: String
    var id: String { location.path }

    private static let loaders = ["wine", "wine64"]
    private static let bundleNames = ["Wine Stable", "Wine Devel", "Wine Development", "Wine Staging"]

    static func installed() -> [Self] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations = [Bundle.main.bundleURL.deletingLastPathComponent(),
                         URL(fileURLWithPath: "/Applications", isDirectory: true),
                         home.appendingPathComponent("Applications", isDirectory: true),
                         WineInstaller.directory]
        let commands = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"].flatMap { directory in
            loaders.compactMap { name in resolve(URL(fileURLWithPath: "\(directory)/\(name)")) }
        }
        return locations.flatMap(bundles) + commands
    }

    static func bundles(in directory: URL) -> [Self] {
        let standard = bundleNames.map { directory.appendingPathComponent("\($0).app") }
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles)) ?? []
        let other = entries.filter {
            $0.pathExtension.lowercased() == "app" && $0.lastPathComponent.lowercased().hasPrefix("wine")
                && !bundleNames.contains($0.deletingPathExtension().lastPathComponent)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return (standard + other).compactMap(resolve)
    }

    static func resolve(_ location: URL) -> Self? {
        guard location.isFileURL else { return nil }
        let resolved = location.standardizedFileURL.resolvingSymlinksInPath()
        if resolved.pathExtension.lowercased() == "app" {
            for directory in ["Contents/Resources/wine/bin", "Contents/MacOS"] {
                for loader in loaders {
                    let candidate = resolved.appendingPathComponent(directory).appendingPathComponent(loader)
                    if let executable = executableFile(candidate) {
                        return Self(location: resolved, executable: executable, name: bundleName(resolved))
                    }
                }
            }
            return nil
        }

        guard loaders.contains(location.lastPathComponent), let executable = executableFile(resolved) else { return nil }
        var parent = executable.deletingLastPathComponent()
        while parent.path.count > 1 {
            if parent.pathExtension.lowercased() == "app" {
                if let runtime = resolve(parent), runtime.executable == executable { return runtime }
                return Self(location: location.standardizedFileURL, executable: executable, name: bundleName(parent))
            }
            parent.deleteLastPathComponent()
        }
        return Self(location: location.standardizedFileURL, executable: executable, name: "Wine (\(location.lastPathComponent))")
    }

    private static func executableFile(_ url: URL) -> URL? {
        let executable = url.resolvingSymlinksInPath()
        guard (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return executable
    }

    private static func bundleName(_ url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let bundle = Bundle(url: url)
        guard let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty, !name.hasSuffix(" \(version)") else { return name }
        return "\(name) \(version)"
    }

    func launch(_ command: WineCommand, in bottle: URL, sync: WineSync, log: URL,
                onExit: @escaping @Sendable (Int32, Bool) -> Void) throws -> Process {
        let workingDirectory: URL
        let tool: URL
        let arguments: [String]
        switch command {
        case .exe(let file):
            tool = executable
            arguments = [file.path]
            workingDirectory = file.deletingLastPathComponent()
        case .msi(let file):
            tool = executable
            arguments = ["msiexec", "/i", ".\\\(file.lastPathComponent)"]
            workingDirectory = file.deletingLastPathComponent()
        case .configuration:
            tool = executable
            arguments = ["winecfg"]
            workingDirectory = bottle
        case .winetricks(let recipe):
            guard let winetricks = Self.winetricks else { throw LauncherError.missingWinetricks }
            guard Requirement.isRecipe(recipe) else { throw LauncherError.invalidRecipe }
            tool = winetricks
            arguments = ["--no-isolate", recipe]
            workingDirectory = bottle
        }

        let header = "Wine: \(executable.path)\nCommand: \(tool.path) \(arguments.joined(separator: " "))\nSync: \(sync.label)\n\n"
        try Data(header.utf8).write(to: log, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        try output.seekToEnd()

        let child = Process()
        child.executableURL = tool
        child.arguments = arguments
        child.currentDirectoryURL = workingDirectory
        child.standardOutput = output
        child.standardError = output
        child.standardInput = FileHandle.nullDevice
        var environment = self.environment(in: bottle)
        environment["WINEESYNC"] = sync == .esync ? "1" : "0"
        environment["WINEMSYNC"] = sync == .msync ? "1" : "0"
        if case .winetricks = command {
            environment["WINE"] = executable.path
            environment["WINESERVER"] = try wineServer().path
            environment["WINETRICKS_LATEST_VERSION_CHECK"] = "disabled"
        }
        child.environment = environment
        child.terminationHandler = { process in
            onExit(process.terminationStatus, process.terminationReason == .uncaughtSignal)
        }
        try child.run()
        return child
    }

    func stop(_ bottle: URL, onExit: @escaping @Sendable (Int32, Bool) -> Void) throws -> Process {
        let process = Process()
        process.executableURL = try wineServer()
        process.arguments = ["-k"]
        process.environment = environment(in: bottle)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            onExit(process.terminationStatus, process.terminationReason == .uncaughtSignal)
        }
        try process.run()
        return process
    }

    private func environment(in bottle: URL) -> [String: String] {
        var variables = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "\(executable.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "WINEPREFIX": BottleStore.prefix(in: bottle).path
        ]
        variables["TMPDIR"] = ProcessInfo.processInfo.environment["TMPDIR"]
        return variables
    }

    static func stopJob(_ process: Process) throws -> Bool {
        guard process.isRunning else { return false }
        let pid = process.processIdentifier
        guard pid > 1 else { return false }
        // A Winetricks job can have downloaders and installer helpers in its own process group.
        let target = getpgid(pid) == pid ? -pid : pid
        if kill(target, SIGKILL) == 0 { return true }
        if errno == ESRCH { return false }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
    }

    private func wineServer() throws -> URL {
        let server = executable.deletingLastPathComponent().appendingPathComponent("wineserver")
        guard FileManager.default.isExecutableFile(atPath: server.path) else { throw LauncherError.missingWineServer }
        return server
    }

    static var winetricks: URL? {
        ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
            .map { URL(fileURLWithPath: "\($0)/winetricks") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

enum WineCommand {
    case exe(URL), msi(URL), configuration, winetricks(String)
}

enum WineSync: String, Codable, CaseIterable {
    case standard, esync, msync

    var label: String {
        switch self {
        case .standard: "Default"
        case .esync: "eSync"
        case .msync: "mSync"
        }
    }
}

struct BottleSettings: Codable {
    var programs: [String] = []
    var sync: WineSync = .standard
    var requirements: [Requirement] = []
    var wineLocation: String?
    var displayName: String?
}

struct Requirement: Codable, Identifiable {
    enum Kind: String, Codable { case winetricks, installer }
    enum Result: String, Codable { case pending, finished, failed, stopped }

    var id = UUID()
    let kind: Kind
    let value: String
    var result: Result = .pending

    static let frameworkVersions = [
        ("4.8", "dotnet48"), ("4.7.2", "dotnet472"), ("4.7.1", "dotnet471"),
        ("4.6.2", "dotnet462"), ("4.6.1", "dotnet461"), ("4.6", "dotnet46"),
        ("4.5.2", "dotnet452"), ("4.5", "dotnet45"), ("4.0", "dotnet40"),
        ("3.5 SP1", "dotnet35sp1"), ("3.5", "dotnet35"),
        ("3.0 SP1", "dotnet30sp1"), ("3.0", "dotnet30"),
        ("2.0 SP2", "dotnet20sp2"), ("2.0 SP1", "dotnet20sp1"), ("2.0", "dotnet20"),
        ("1.1 SP1", "dotnet11sp1"), ("1.1", "dotnet11")
    ]
    static let visualCppVersions = [
        ("2015–2022", "vcrun2022"), ("2019", "vcrun2019"), ("2017", "vcrun2017"),
        ("2015", "vcrun2015"), ("2013", "vcrun2013"), ("2012", "vcrun2012"),
        ("2010", "vcrun2010"), ("2008", "vcrun2008"), ("2005", "vcrun2005"),
        ("2003 (.NET Visual C++ 7.1)", "vcrun2003"), ("6.0 SP6", "vcrun6sp6"), ("6.0", "vcrun6")
    ]
    static let otherRecipes = [
        ("Microsoft Core Fonts", "corefonts"),
        ("Direct3D Shader Compiler 47", "d3dcompiler_47")
    ]

    static func presetName(_ verb: String) -> String? {
        if let version = frameworkVersions.first(where: { $0.1 == verb })?.0 { return ".NET Framework \(version)" }
        if let version = visualCppVersions.first(where: { $0.1 == verb })?.0 { return "Visual C++ \(version)" }
        return otherRecipes.first { $0.1 == verb }?.0
    }

    var name: String {
        switch kind {
        case .installer: URL(fileURLWithPath: value).lastPathComponent
        case .winetricks: Self.presetName(value) ?? value
        }
    }

    static func isRecipe(_ value: String) -> Bool {
        guard value.count <= 100,
              value.range(of: #"\A[A-Za-z0-9_]+(=[A-Za-z0-9_+,-]+)?\z"#, options: .regularExpression) != nil,
              let verb = value.split(separator: "=").first else { return false }
        let commands = ["annihilate", "arch", "prefix", "shell", "winecmd", "die", "list", "help",
                        "apps", "benchmarks", "dlls", "fonts", "settings", "main", "folder", "winecfg",
                        "regedit", "taskmgr", "explorer", "uninstaller", "attended", "unattended"]
        return !commands.contains(verb.lowercased())
    }
}

enum AppData {
    static let directory: URL = {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        let current = support.appendingPathComponent("winedows", isDirectory: true)
        let legacy = support.appendingPathComponent("Wine Translator", isDirectory: true)
        // Existing bottles may refer to their original locations through absolute EXE paths.
        if !FileManager.default.fileExists(atPath: current.path),
           (try? legacy.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return legacy
        }
        return current
    }()
}

struct Bottle: Identifiable {
    let id: String
    let name: String

    static func byName(_ lhs: Bottle, _ rhs: Bottle) -> Bool {
        lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

struct BottleStore {
    let root: URL

    init() {
        root = AppData.directory.appendingPathComponent("Bottles", isDirectory: true)
    }

    func list() throws -> [Bottle] {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        return try files.contentsOfDirectory(at: root,
                                             includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                             options: .skipsHiddenFiles)
            .filter {
                let values = try $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values.isDirectory == true && values.isSymbolicLink != true
            }
            .map { url in
                let id = url.lastPathComponent
                return Bottle(id: id, name: (try? load(id))?.displayName ?? id)
            }
            .sorted(by: Bottle.byName)
    }

    func create(_ input: String) throws -> Bottle {
        let name = try validatedName(input, among: list())
        let files = FileManager.default
        let id = files.fileExists(atPath: folder(name).path) ? UUID().uuidString : name
        let directory = folder(id)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        if id != name {
            do {
                try save(BottleSettings(displayName: name), in: id)
            } catch {
                _ = rmdir(directory.path)
                throw error
            }
        }
        return Bottle(id: id, name: name)
    }

    func rename(_ id: String, to input: String) throws -> (Bottle, BottleSettings) {
        let bottles = try list()
        guard let current = bottles.first(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        let name = try validatedName(input, among: bottles.filter { $0.id != id })
        var settings = try load(id)
        if name != current.name {
            // Keep the prefix path stable for Wine and saved absolute paths.
            settings.displayName = name == id ? nil : name
            try save(settings, in: id)
        }
        return (Bottle(id: id, name: name), settings)
    }

    private func validatedName(_ input: String, among bottles: [Bottle]) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 100,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil else {
            throw LauncherError.invalidBottleName
        }
        guard !bottles.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw LauncherError.duplicateBottle
        }
        return name
    }

    func folder(_ id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    static func prefix(in bottle: URL) -> URL {
        bottle.appendingPathComponent("Prefix", isDirectory: true)
    }

    func load(_ id: String) throws -> BottleSettings {
        do {
            let data = try Data(contentsOf: settingsFile(id))
            return try JSONDecoder().decode(BottleSettings.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return BottleSettings()
        }
    }

    func save(_ settings: BottleSettings, in id: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(settings).write(to: settingsFile(id), options: .atomic)
    }

    private func settingsFile(_ id: String) -> URL {
        folder(id).appendingPathComponent("Bottle.json")
    }
}

enum LauncherError: LocalizedError {
    case invalidBottleName, duplicateBottle, invalidEXE, invalidRuntime
    case invalidInstaller, invalidRecipe, missingWinetricks, missingWineServer, duplicateRequirement

    var errorDescription: String? {
        switch self {
        case .invalidBottleName: "Enter a bottle name up to 100 bytes without slashes, colons, or a leading dot."
        case .duplicateBottle: "A bottle already uses that name."
        case .invalidEXE: "Choose a readable Windows .exe file."
        case .invalidRuntime: "Choose a Wine app or the wine or wine64 executable inside a Wine installation."
        case .invalidInstaller: "The installer is missing or unreadable. Choose its current .exe or .msi file."
        case .invalidRecipe: "Enter one Winetricks recipe name, such as corefonts or graphics=mac."
        case .missingWinetricks: "Install Winetricks from Homebrew or MacPorts to use recipes."
        case .missingWineServer: "The selected Wine installation is missing its wineserver executable."
        case .duplicateRequirement: "That requirement is already saved in this bottle."
        }
    }
}
