import Foundation

struct WinetricksProgress {
    let wine: URL
    private(set) var message: String?
    private var component: String
    private var download: String?
    private var unfinishedLine = ""

    init(wine: URL, recipe: String) {
        self.wine = wine
        component = Requirement.presetName(recipe) ?? recipe
    }

    mutating func append(_ data: Data) {
        unfinishedLine += String(decoding: data, as: UTF8.self)
        let lines = unfinishedLine.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for line in lines.dropLast() { read(line) }
        unfinishedLine = String(lines.last?.suffix(4_096) ?? "")
    }

    private mutating func read(_ line: Substring) {
        if line.hasPrefix("Downloading "),
           let address = line.split(separator: " ").dropFirst().first,
           let file = URL(string: String(address))?.lastPathComponent, !file.isEmpty {
            download = file
            message = "Downloading \(file)…"
        } else if line.hasPrefix("Executing ") {
            let finishedDownload = download != nil
            download = nil
            let wineCommand = "Executing \(wine.path) "
            if line.hasPrefix("Executing load_"),
               let verb = line.dropFirst("Executing load_".count).split(separator: " ").first,
               let name = Requirement.presetName(String(verb)) {
                component = name
                message = "Preparing \(component)…"
            } else if line.hasPrefix(wineCommand),
                      let executable = line.dropFirst(wineCommand.count).split(separator: " ").first {
                let name = executable.lowercased()
                if name == "msiexec" || name == "msiexec.exe" {
                    message = "Running Windows Installer…"
                } else if name.hasSuffix(".exe") && !["cmd.exe", "regedit.exe", "wineboot.exe"].contains(name) {
                    let file = executable.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? executable
                    message = "Running setup (\(file))…"
                }
            } else if finishedDownload {
                message = "Preparing \(component)…"
            }
        } else if let download {
            let columns = line.split(whereSeparator: \.isWhitespace)
            // Curl's progress meter uses carriage returns and reports one row per update.
            if columns.count == 12, columns[1] != "0", columns[8].contains(":"),
               let percent = Int(columns[2]), (0...100).contains(percent) {
                message = "Downloading \(download) (\(percent)%)…"
            }
        }
    }
}
