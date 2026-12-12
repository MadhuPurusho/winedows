import AppKit
import SwiftUI

private let canvas = Color(red: 0.067, green: 0.063, blue: 0.090)
private let panel = Color(red: 0.103, green: 0.094, blue: 0.134)
private let accent = Color(red: 0.82, green: 0.69, blue: 1)
private let separator = Color.white.opacity(0.09)

struct LauncherView: View {
    @AppStorage("LibraryCardSize") private var cardSize = LibraryCardSize.standard
    @State private var launcher = Launcher()
    @State private var entries: [String: BottleLibraryEntry] = [:]
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var isDropTarget = false
    @State private var isNamingBottle = false
    @State private var isShowingSettings = false
    @State private var newBottleName = ""
    @State private var bottleNameAction = BottleNameAction.create(nil)

    private var visibleBottles: [Bottle] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return launcher.bottles.filter { bottle in
            query.isEmpty || bottle.name.localizedStandardContains(query)
                || (entries[bottle.id]?.searchNames.contains { $0.localizedStandardContains(query) } ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(separator).frame(height: 1)
            HStack(spacing: 0) {
                library
                Rectangle().fill(separator).frame(width: 1)
                bottlePanel
                    .frame(width: 310)
                    .background(panel)
            }
            Rectangle().fill(separator).frame(height: 1)
            HStack(spacing: 12) {
                OperationStatus(launcher: launcher)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)
            .background(panel)
        }
        .background(canvas)
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(.dark)
        .tint(accent)
        .task(id: launcher.libraryRevision) {
            let bottles = launcher.bottles
            let scan = Task.detached(priority: .utility) {
                var catalog: [String: BottleLibraryEntry] = [:]
                let store = BottleStore()
                for bottle in bottles {
                    if Task.isCancelled { break }
                    catalog[bottle.id] = BottleLibraryEntry(bottle, in: store)
                }
                return catalog
            }
            let catalog = await withTaskCancellationHandler {
                await scan.value
            } onCancel: {
                scan.cancel()
            }
            if !Task.isCancelled { entries = catalog }
        }
        .alert(bottleNameAction.title, isPresented: $isNamingBottle) {
            TextField("Name", text: $newBottleName)
            Button("Cancel", role: .cancel) {}
            Button(bottleNameAction.confirmation) {
                switch bottleNameAction {
                case .create(let program): launcher.createBottle(newBottleName, for: program)
                case .rename(let bottle): launcher.renameBottle(bottle.id, to: newBottleName)
                }
            }
        } message: {
            Text("Give this Windows environment a name.")
        }
        .sheet(isPresented: $isShowingSettings) {
            BottleSettingsView(launcher: launcher)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 29, height: 29)
                .accessibilityHidden(true)
            Text("winedows")
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            Menu {
                Button("Empty Bottle…") { nameBottle(.create(nil)) }
                Button("Bottle for This EXE…") { nameBottle(.create(launcher.program)) }
                    .disabled(launcher.program == nil)
            } label: {
                Label("New Bottle", systemImage: "plus")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .disabled(launcher.isRunning)
        }
        .padding(.leading, 84)
        .padding(.trailing, 24)
        .frame(height: 52)
        .background(panel)
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Library")
                        .font(.system(size: 31, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(search.isEmpty
                         ? "\(launcher.bottles.count) \(launcher.bottles.count == 1 ? "bottle" : "bottles")"
                         : "\(visibleBottles.count) of \(launcher.bottles.count) bottles")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                searchField
                cardSizeMenu
                Button(action: launcher.refreshLibrary) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help("Refresh Library")
                .accessibilityLabel("Refresh Library")
                .disabled(launcher.isRunning)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 18)

            if visibleBottles.isEmpty {
                if launcher.bottles.isEmpty {
                    ContentUnavailableView("No Bottles", systemImage: "square.stack",
                                           description: Text("Use New Bottle to add a Windows environment."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cardSize.width.lowerBound,
                                                          maximum: cardSize.width.upperBound), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 18) {
                        ForEach(visibleBottles) { bottle in
                            let entry = entries[bottle.id] ?? BottleLibraryEntry()
                            BottleTile(
                                entry: entry,
                                name: bottle.name,
                                isSelected: bottle.id == launcher.selectedBottleID,
                                canSelect: !launcher.isRunning,
                                canPlay: !launcher.isRunning && (bottle.id != launcher.selectedBottleID || launcher.canConfigure),
                                select: {
                                    if bottle.id != launcher.selectedBottleID { launcher.selectBottle(bottle.id) }
                                },
                                play: { launcher.runSavedProgram($0, in: bottle.id) },
                                rename: { nameBottle(.rename(bottle)) }
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 3)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var cardSizeMenu: some View {
        Menu {
            Picker("Card Size", selection: $cardSize) {
                ForEach(LibraryCardSize.allCases, id: \.self) { size in
                    Text(size.rawValue).tag(size)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Card Size")
        .accessibilityLabel("Card Size")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search library", text: $search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 180, height: 34)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(separator)
                .allowsHitTesting(false)
        }
    }

    private var bottlePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let bottle = launcher.currentBottle {
                    bottleHeading(bottle)
                }
                filePicker
                bottleControls
                    .disabled(launcher.isRunning)
                wineControls
                    .disabled(launcher.settings == nil || launcher.isRunning)
            }
            .padding(22)
        }
        .defaultScrollAnchor(.top)
    }

    private func bottleHeading(_ bottle: Bottle) -> some View {
        HStack(spacing: 12) {
            BottleIcon(data: entries[bottle.id]?.icon, size: 23)
                .frame(width: 42, height: 42)
                .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 4) {
                Text("Selected Bottle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(bottle.name)
                    .font(.title2.bold())
                    .lineLimit(2)
                    .help(bottle.name)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Button {
                nameBottle(.rename(bottle))
            } label: {
                Image(systemName: "pencil")
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rename Bottle")
            .help("Rename Bottle")
            .disabled(launcher.isRunning)
        }
    }

    private var filePicker: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 5) {
                Label(launcher.program?.lastPathComponent ?? "Drop a Windows EXE",
                      systemImage: launcher.program == nil ? "arrow.down.document" : "doc.fill")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(launcher.program?.deletingLastPathComponent().path ?? "Installer or standalone program")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(accent.opacity(isDropTarget ? 0.20 : 0.05), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(accent.opacity(isDropTarget ? 0.92 : 0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !launcher.isRunning, urls.count == 1, let url = urls.first else { return false }
                return launcher.selectProgram(url)
            } isTargeted: { isDropTarget = $0 }

            HStack {
                Button("Choose EXE…", action: launcher.chooseProgram)
                    .keyboardShortcut("o")
                Spacer(minLength: 2)
                if let programs = launcher.settings?.programs, !programs.isEmpty {
                    Menu("Saved EXEs") {
                        ForEach(programs, id: \.self) { path in
                            Button(path) { launcher.selectSavedProgram(path) }
                        }
                        if let path = launcher.program?.path, programs.contains(path) {
                            Divider()
                            Button("Forget Selected Path") { launcher.forgetProgram(path) }
                        }
                    }
                    .fixedSize()
                }
            }

            Button(action: launcher.run) {
                Label("Run EXE", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(searchFocused ? nil : .defaultAction)
            .disabled(!launcher.canRun)
        }
        .disabled(launcher.isRunning)
    }

    private var bottleControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(spacing: 8) {
                Button {
                    isShowingSettings = true
                } label: {
                    Label("Settings…", systemImage: "slider.horizontal.3")
                }
                .disabled(launcher.settings == nil)
                Button {
                    NSWorkspace.shared.open(launcher.windowsDrive)
                } label: {
                    Label("Open C: Drive", systemImage: "folder")
                }
                .disabled(!launcher.hasWindowsDrive)
            }
        }
    }

    private var wineControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Wine Version")
                .font(.subheadline.weight(.semibold))
            Picker("Wine Version", selection: Binding(
                get: { launcher.settings?.wineLocation },
                set: { launcher.selectWineVersion($0) }
            )) {
                Text(launcher.defaultRuntime.map { "Default (\($0.name))" } ?? "Default")
                    .tag(nil as String?)
                ForEach(launcher.wineVersions) { version in
                    Text(launcher.wineVersionLabel(version)).tag(Optional(version.id))
                }
                if let path = launcher.settings?.wineLocation, launcher.runtime == nil {
                    Text("Saved version unavailable").tag(Optional(path))
                }
            }
            .labelsHidden()
            .help(launcher.runtime?.location.path ?? "Select a Wine version for this bottle.")
            Menu("Add Wine") {
                Button("Install Wine \(WineInstaller.version)", action: launcher.installWine)
                Button("Choose Installed Version…", action: launcher.chooseRuntime)
                Link("Browse Wine Releases…", destination: URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases")!)
            }
            .fixedSize()
        }
    }

    private func nameBottle(_ action: BottleNameAction) {
        bottleNameAction = action
        switch action {
        case .create(let program): newBottleName = program.map(launcher.suggestBottleName) ?? ""
        case .rename(let bottle): newBottleName = bottle.name
        }
        isNamingBottle = true
    }

    private enum BottleNameAction {
        case create(URL?)
        case rename(Bottle)

        var title: String {
            switch self {
            case .create: "New Bottle"
            case .rename: "Rename Bottle"
            }
        }

        var confirmation: String {
            switch self {
            case .create: "Create"
            case .rename: "Rename"
            }
        }
    }
}

private enum LibraryCardSize: String, CaseIterable {
    case standard = "Standard"
    case large = "Large"
    case extraLarge = "Extra Large"

    var width: ClosedRange<CGFloat> {
        switch self {
        case .standard: 128...160
        case .large: 164...199
        case .extraLarge: 204...276
        }
    }
}

private struct BottleTile: View {
    let entry: BottleLibraryEntry
    let name: String
    let isSelected: Bool
    let canSelect: Bool
    let canPlay: Bool
    let select: () -> Void
    let play: (String) -> Void
    let rename: () -> Void

    @State private var cover: NSImage?
    @State private var refresh = 0
    @State private var lastRefresh = 0
    @State private var hovered = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: select) {
                VStack(spacing: 0) {
                    Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay { artwork.accessibilityHidden(true) }
                        .clipped()
                    Text(name)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.leading, 10)
                        .padding(.trailing, 36)
                        .frame(maxWidth: .infinity, minHeight: 47, maxHeight: 47, alignment: .leading)
                        .background(isSelected ? accent.opacity(0.13) : panel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(name)
            .disabled(!canSelect)
            .contextMenu {
                Button("Rename Bottle…", action: rename)
                    .disabled(!canSelect)
                Button("Refresh Artwork") { refresh += 1 }
                    .disabled(entry.artworkTitles.isEmpty)
            }

            Button {
                if let path = entry.savedProgram { play(path) }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(accent.opacity(0.13), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canPlay || entry.savedProgram == nil)
            .opacity(canPlay && entry.savedProgram != nil ? 1 : 0.37)
            .accessibilityLabel("Run saved EXE in \(name)")
            .help(entry.savedProgram.map { "Run \(URL(fileURLWithPath: $0).lastPathComponent)" } ?? "Run an EXE to save it to this bottle")
            .padding(.trailing, 7)
            .padding(.bottom, 9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(isSelected ? accent : hovered ? accent.opacity(0.48) : separator,
                              lineWidth: isSelected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
        .task(id: ArtworkRequest(titles: entry.artworkTitles, originalTitles: entry.originalArtworkTitles, refresh: refresh)) {
            let shouldRefresh = refresh != lastRefresh
            lastRefresh = refresh
            let data = await LibraryArtwork.shared.cover(for: entry.artworkTitles, originalTitles: entry.originalArtworkTitles,
                                                         refresh: shouldRefresh)
            if !Task.isCancelled { cover = data.flatMap(NSImage.init(data:)) }
        }
    }

    private var artwork: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let iconScale = size.width / 130
            ZStack {
                LinearGradient(colors: fallbackColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                if let cover {
                    let image = Image(nsImage: cover).resizable().interpolation(.high)
                    if cover.size.width > cover.size.height {
                        image.scaledToFill()
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .blur(radius: 20)
                            .overlay(.black.opacity(0.45))
                        image.scaledToFit()
                            .frame(width: size.width, height: size.height)
                    } else {
                        image.scaledToFill()
                            .frame(width: size.width, height: size.height)
                    }
                } else {
                    ZStack {
                        Circle().fill(.white.opacity(0.045)).frame(width: 92 * iconScale)
                        Circle().strokeBorder(.white.opacity(0.13)).frame(width: 72 * iconScale)
                        BottleIcon(data: entry.icon, size: 39 * iconScale)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topTrailing) {
                if cover != nil, let icon = entry.icon, let image = NSImage(data: icon) {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: 18 * iconScale, height: 18 * iconScale)
                        .padding(5)
                        .background(.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 7))
                        .padding(7)
                }
            }
        }
    }

    private var fallbackColors: [Color] {
        let hue = Double(name.utf8.reduce(UInt32(0)) { ($0 &* 31) &+ UInt32($1) } % 100) / 100
        return [Color(hue: hue, saturation: 0.53, brightness: 0.40),
                Color(hue: hue, saturation: 0.40, brightness: 0.15)]
    }

    private struct ArtworkRequest: Equatable {
        let titles: [String]
        let originalTitles: [String]
        let refresh: Int
    }
}

private struct BottleIcon: View {
    let data: Data?
    let size: CGFloat

    var body: some View {
        Group {
            if let data, let icon = NSImage(data: data) {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "shippingbox")
                    .font(.system(size: size * 0.85, weight: .light))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
