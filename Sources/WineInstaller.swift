import CryptoKit
import Foundation

enum WineInstaller {
    static let version = "11.23"
    static let release = URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-devel-11.23-macos-x64.tar.xz")!
    private static let checksum = "65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40"

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wine Translator/Runtimes", isDirectory: true)
    }

    static var installedLocation: URL {
        directory.appendingPathComponent("Wine Devel \(version).app", isDirectory: true)
    }

    static func install() async throws -> URL {
        let files = FileManager.default
        if WineRuntime.resolve(installedLocation) != nil { return installedLocation }
        let (archive, response) = try await URLSession.shared.download(from: release)
        defer { try? files.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.download }

        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == checksum else { throw InstallError.checksum }

        let stage = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf", archive.path, "-C", stage.path]
        tar.standardInput = FileHandle.nullDevice
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        let runtime = stage.appendingPathComponent("Wine Devel.app", isDirectory: true)
        guard tar.terminationStatus == 0, WineRuntime.resolve(runtime) != nil else { throw InstallError.archive }
        try Task.checkCancellation()
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try files.moveItem(at: runtime, to: installedLocation)
        return installedLocation
    }

    private enum InstallError: LocalizedError {
        case download, checksum, archive

        var errorDescription: String? {
            switch self {
            case .download: "Wine’s publisher could not serve the download. Try again shortly."
            case .checksum: "The download didn’t match the published Wine checksum. Try again."
            case .archive: "Couldn’t unpack the Wine runtime."
            }
        }
    }
}
