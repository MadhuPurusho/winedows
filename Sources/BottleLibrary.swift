import Foundation

struct BottleLibraryEntry {
    let savedProgram: String?
    let icon: Data?
    let searchNames: [String]
    let artworkTitles: [String]
    let originalArtworkTitles: [String]

    init() {
        savedProgram = nil
        icon = nil
        searchNames = []
        artworkTitles = []
        originalArtworkTitles = []
    }

    init(_ bottle: Bottle, in store: BottleStore) {
        let name = bottle.name
        let settings = try? store.load(bottle.id)
        let saved = (settings?.programs ?? []).map { URL(fileURLWithPath: $0) }
        let available = saved.filter(Self.isReadableFile)
        savedProgram = available.first?.path

        let prefix = BottleStore.prefix(in: store.folder(bottle.id))
        let drive = prefix.appendingPathComponent("drive_c", isDirectory: true)
        let registered = Self.registryApps(in: prefix, drive: drive) + Self.epicApps(in: drive)
        let installed = registered + Self.installedFolders(in: drive)

        let executableNames = saved.map { $0.deletingPathExtension().lastPathComponent }
        let installedNames = installed.map(\.name)
        searchNames = installedNames + executableNames

        let bottleKey = LibraryTitle.key(name)
        let primaryApps = installed.filter { LibraryTitle.key($0.name) == bottleKey }
        let appFiles = installed.compactMap(\.icon)
        let programFiles = available.filter {
            LibraryTitle.query($0.deletingPathExtension().lastPathComponent) != nil
        }
        var triedIcons = Set<URL>()
        icon = (primaryApps.compactMap(\.icon) + programFiles + appFiles)
            .filter { triedIcons.insert($0).inserted }.prefix(8).lazy.compactMap(WindowsIcon.read).first

        let originalName = name != bottle.id && UUID(uuidString: bottle.id) == nil ? [bottle.id] : []
        let recognizedApps = registered.map(\.name) + executableNames
        artworkTitles = Self.artworkQueries([name] + recognizedApps + originalName + installedNames)
        originalArtworkTitles = originalName.isEmpty ? [] : Self.artworkQueries(originalName + recognizedApps + installedNames)
    }

    private static func artworkQueries(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return Array(names
            .compactMap(LibraryTitle.query)
            .filter { seen.insert(LibraryTitle.key($0)).inserted }
            .prefix(5))
    }

    private struct InstalledApp {
        let name: String
        let icon: URL?
    }

    private static func registryApps(in prefix: URL, drive: URL) -> [InstalledApp] {
        var result: [InstalledApp] = []
        for registryName in ["user.reg", "system.reg"] {
            let url = prefix.appendingPathComponent(registryName)
            guard let text = smallTextFile(url, maxSize: 16 * 1024 * 1024) else { continue }
            var isUninstallEntry = false
            var name: String?
            var icon: URL?

            for line in text.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("[") {
                    if let name { result.append(InstalledApp(name: name, icon: icon)) }
                    name = nil
                    icon = nil
                    isUninstallEntry = line.localizedCaseInsensitiveContains(#"\\CurrentVersion\\Uninstall\\"#)
                } else if isUninstallEntry {
                    if let value = quotedValue(line, prefix: #""DisplayName"="#),
                       LibraryTitle.query(value) != nil {
                        name = value
                    }
                    if let value = quotedValue(line, prefix: #""DisplayIcon"="#) {
                        let path = value.replacingOccurrences(of: #",\s*-?\d+$"#, with: "", options: .regularExpression)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                        icon = cDriveURL(for: path, in: drive)
                    }
                }
            }
            if let name { result.append(InstalledApp(name: name, icon: icon)) }
        }
        return result
    }

    private static func epicApps(in drive: URL) -> [InstalledApp] {
        struct Manifest: Decodable {
            let DisplayName: String
            let InstallLocation: String?
            let LaunchExecutable: String?
        }
        let manifests = drive.appendingPathComponent("ProgramData/Epic/EpicGamesLauncher/Data/Manifests", isDirectory: true)
        return contents(of: manifests).compactMap { url in
            guard url.pathExtension == "item", let text = smallTextFile(url, maxSize: 256 * 1024),
                  let app = try? JSONDecoder().decode(Manifest.self, from: Data(text.utf8)),
                  LibraryTitle.query(app.DisplayName) != nil else { return nil }
            let folder = app.InstallLocation.flatMap { cDriveURL(for: $0, in: drive) }
            let executable = app.LaunchExecutable?.replacingOccurrences(of: "\\", with: "/")
            let icon = executable.flatMap { folder?.appendingPathComponent($0) }
            return InstalledApp(name: app.DisplayName, icon: icon)
        }
    }

    private static func cDriveURL(for path: String, in drive: URL) -> URL? {
        guard path.prefix(3).lowercased() == "c:\\" else { return nil }
        let components = path.dropFirst(3).split(separator: "\\")
        guard !components.contains(".."), !components.isEmpty else { return nil }
        return drive.appendingPathComponent(components.joined(separator: "/"))
    }

    private static func installedFolders(in drive: URL) -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for location in ["Program Files", "Program Files (x86)", "Games", "GOG Games"] {
            let root = drive.appendingPathComponent(location, isDirectory: true)
            let steamApps = root.appendingPathComponent("Steam/steamapps", isDirectory: true)
            for manifest in contents(of: steamApps) where manifest.pathExtension == "acf" && manifest.lastPathComponent.hasPrefix("appmanifest_") {
                guard let text = smallTextFile(manifest, maxSize: 256 * 1024),
                      let name = text.split(whereSeparator: \.isNewline).lazy.compactMap({
                          quotedValue($0.drop(while: \.isWhitespace), prefix: #""name""#)
                      }).first else { continue }
                apps.append(InstalledApp(name: name, icon: nil))
            }

            for folder in contents(of: root).prefix(64) where isDirectory(folder) {
                let name = folder.lastPathComponent
                guard LibraryTitle.query(name) != nil else { continue }
                let files = contents(of: folder)
                if let executable = firstApp(in: files, named: name) {
                    apps.append(InstalledApp(name: name, icon: executable))
                } else {
                    for child in files.prefix(24) where isDirectory(child) {
                        let name = child.lastPathComponent
                        guard LibraryTitle.query(name) != nil,
                              let executable = firstApp(in: contents(of: child), named: name) else { continue }
                        apps.append(InstalledApp(name: name, icon: executable))
                    }
                }
            }
        }
        return apps
    }

    private static func firstApp(in files: [URL], named name: String) -> URL? {
        let executables = files.filter {
            $0.pathExtension.lowercased() == "exe"
                && LibraryTitle.query($0.deletingPathExtension().lastPathComponent) != nil && isReadableFile($0)
        }
        return executables.first { LibraryTitle.key($0.deletingPathExtension().lastPathComponent) == LibraryTitle.key(name) }
            ?? executables.first
    }

    private static func quotedValue(_ line: Substring, prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard value.count >= 2, value.first == "\"", value.last == "\"" else { return nil }
        return value.dropFirst().dropLast()
            .replacingOccurrences(of: #"\\""#, with: "\"")
            .replacingOccurrences(of: #"\\\\"#, with: "\\")
    }

    private static func smallTextFile(_ url: URL, maxSize: Int) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= maxSize else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func contents(of directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                       options: .skipsHiddenFiles)) ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private static func isReadableFile(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isReadableFile(atPath: url.path)
    }
}

enum LibraryTitle {
    private static let generic = Set([
        "app", "application", "autorun", "bin", "binaries", "bottle", "common files", "default",
        "epic games", "epic games launcher", "epicgameslauncher", "game", "games", "installer", "launcher",
        "microsoft", "program files", "program files x86", "setup", "steam", "steamapps", "test", "update",
        "updater", "win32", "win64", "windows", "windows app", "windows media player", "windows nt", "wine"
    ].map(key))

    static func query(_ title: String) -> String? {
        let cleaned = title.replacingOccurrences(of: #"([a-z])([A-Z])|([A-Za-z])([0-9])|([0-9])([A-Za-z])"#,
                                                with: "$1$3$5 $2$4$6", options: .regularExpression)
            .replacingOccurrences(of: #"[_\-]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = key(cleaned)
        guard normalized.count >= 2, cleaned.utf8.count <= 120, !generic.contains(normalized),
              cleaned.rangeOfCharacter(from: .letters) != nil,
              cleaned.rangeOfCharacter(from: .controlCharacters) == nil,
              !normalized.hasPrefix("unins"), !normalized.hasPrefix("vcredist"),
              !normalized.hasPrefix("redist"), !normalized.hasPrefix("microsoftvisualc"),
              !normalized.hasPrefix("microsoftnet"), !normalized.hasPrefix("directx"),
              !normalized.hasPrefix("setup"), !normalized.hasSuffix("uninstaller") else { return nil }
        return cleaned
    }

    static func key(_ title: String) -> String {
        String(title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    static func matches(_ query: String, _ result: String) -> Bool {
        func numberedKey(_ title: String) -> String {
            let numerals = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7",
                            "viii": "8", "ix": "9", "x": "10"]
            let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }
            return key(words.map { numerals[String($0)] ?? String($0) }.joined())
        }
        return key(query) == key(result) || numberedKey(query) == numberedKey(result)
    }
}
