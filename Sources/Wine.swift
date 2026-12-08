import Foundation

struct WineRuntime {
    let executable: URL
    let name: String

    private static let loaders = ["wine", "wine64"]
    private static let bundleNames = ["Wine Stable", "Wine Devel", "Wine Development", "Wine Staging"]

    static func detect() -> Self? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations = [Bundle.main.bundleURL.deletingLastPathComponent(),
                         URL(fileURLWithPath: "/Applications", isDirectory: true),
                         home.appendingPathComponent("Applications", isDirectory: true)]
        for location in locations {
            for name in bundleNames {
                if let runtime = resolve(location.appendingPathComponent("\(name).app")) { return runtime }
            }
        }

        for directory in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"] {
            for name in loaders {
                if let runtime = resolve(URL(fileURLWithPath: "\(directory)/\(name)")) { return runtime }
            }
        }
        return nil
    }

    static func resolve(_ location: URL) -> Self? {
        guard location.isFileURL else { return nil }
        if location.pathExtension.lowercased() == "app" {
            for directory in ["Contents/Resources/wine/bin", "Contents/MacOS"] {
                for loader in loaders {
                    let candidate = location.appendingPathComponent(directory).appendingPathComponent(loader)
                    if let executable = resolve(candidate)?.executable {
                        return Self(executable: executable, name: location.deletingPathExtension().lastPathComponent)
                    }
                }
            }
            return nil
        }

        guard loaders.contains(location.lastPathComponent) else { return nil }
        let executable = location.resolvingSymlinksInPath()
        guard (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return Self(executable: executable, name: "Wine (\(location.lastPathComponent))")
    }

    func launch(_ app: URL, in bottle: URL, log: URL,
                onExit: @escaping @Sendable (Int32, Bool) -> Void) throws -> Process {
        try Data("Wine: \(executable.path)\nEXE: \(app.path)\n\n".utf8).write(to: log, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        try output.seekToEnd()

        let child = Process()
        child.executableURL = executable
        child.arguments = [app.path]
        child.currentDirectoryURL = app.deletingLastPathComponent()
        child.standardOutput = output
        child.standardError = output
        child.standardInput = FileHandle.nullDevice
        child.environment = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": "\(executable.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/opt/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
            "WINEPREFIX": bottle.appendingPathComponent("Prefix", isDirectory: true).path
        ]
        child.terminationHandler = { process in
            onExit(process.terminationStatus, process.terminationReason == .uncaughtSignal)
        }
        try child.run()
        return child
    }
}

struct BottleStore {
    let root: URL

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        root = home.appendingPathComponent("Library/Application Support/Wine Translator/Bottles", isDirectory: true)
    }

    func list() throws -> [String] {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        return try files.contentsOfDirectory(at: root,
                                             includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                             options: .skipsHiddenFiles)
            .filter {
                let values = try $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values.isDirectory == true && values.isSymbolicLink != true
            }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func create(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 100,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil else {
            throw LauncherError.invalidBottleName
        }
        guard try !list().contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw LauncherError.duplicateBottle
        }
        try FileManager.default.createDirectory(at: folder(name), withIntermediateDirectories: false)
        return name
    }

    func folder(_ name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }
}

enum LauncherError: LocalizedError {
    case invalidBottleName, duplicateBottle, invalidEXE, invalidRuntime

    var errorDescription: String? {
        switch self {
        case .invalidBottleName: "Enter a bottle name under 100 bytes without slashes, colons, or a leading dot."
        case .duplicateBottle: "A bottle already uses that name."
        case .invalidEXE: "Choose a readable Windows .exe file."
        case .invalidRuntime: "Choose a Wine app or the wine or wine64 executable inside a Wine installation."
        }
    }
}
