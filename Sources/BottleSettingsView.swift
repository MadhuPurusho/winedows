import AppKit
import SwiftUI

struct BottleSettingsView: View {
    let launcher: Launcher
    @Environment(\.dismiss) private var dismiss
    @State private var recipe = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(launcher.currentBottle?.name ?? "").font(.title2.bold())

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GroupBox("Wine Settings") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Picker("Synchronization", selection: Binding(
                                    get: { launcher.settings?.sync ?? .standard },
                                    set: { launcher.setSync($0) }
                                )) {
                                    ForEach(WineSync.allCases, id: \.self) { Text($0.label).tag($0) }
                                }
                                .fixedSize()
                                Spacer()
                                Button("Wine Configuration…", action: launcher.configureWine)
                                    .disabled(!launcher.canConfigure)
                            }
                            Text("eSync and mSync require support in your Wine build.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(8)
                    }

                    GroupBox("App Requirements") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Menu("Add Requirement") {
                                    Button("Installer File (.exe or .msi)…", action: launcher.chooseInstaller)
                                    Menu(".NET Framework") {
                                        recipeButtons(Requirement.frameworkVersions)
                                        Divider()
                                        Menu("Microsoft Installers") {
                                            Link("4.8.1…", destination: URL(string: "https://dotnet.microsoft.com/en-us/download/dotnet-framework/net481")!)
                                            Link("4.7…", destination: URL(string: "https://dotnet.microsoft.com/en-us/download/dotnet-framework/net47")!)
                                            Link("4.5.1…", destination: URL(string: "https://dotnet.microsoft.com/en-us/download/dotnet-framework/net451")!)
                                            Link("All Microsoft Downloads…", destination: URL(string: "https://dotnet.microsoft.com/en-us/download/dotnet-framework")!)
                                        }
                                    }
                                    Menu("Visual C++ Redistributables") {
                                        recipeButtons(Requirement.visualCppVersions)
                                        Divider()
                                        Link("More Versions from Microsoft…", destination: URL(string: "https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist/")!)
                                    }
                                    Section("Other Winetricks Recipes") {
                                        recipeButtons(Requirement.otherRecipes)
                                    }
                                }
                                .fixedSize()
                                Spacer()
                                if WineRuntime.winetricks == nil {
                                    Link("Get Winetricks", destination: URL(string: "https://formulae.brew.sh/formula/winetricks")!)
                                }
                            }
                            HStack {
                                TextField("Winetricks recipe", text: $recipe, prompt: Text("Recipe name, e.g. corefonts"))
                                    .textFieldStyle(.roundedBorder)
                                Button("Add Recipe") {
                                    if launcher.addRecipe(recipe) { recipe = "" }
                                }
                                .disabled(recipe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            ForEach(launcher.settings?.requirements ?? []) { requirement in
                                Divider()
                                requirementRow(requirement)
                            }
                        }
                        .padding(8)
                    }
                }
                .disabled(launcher.isRunning)
            }
            .frame(minHeight: 295, idealHeight: 350)

            HStack(alignment: .center, spacing: 12) {
                OperationStatus(launcher: launcher)
                Button("Done") { dismiss() }
            }
        }
        .padding(24)
        .frame(width: 590)
    }

    private func recipeButtons(_ recipes: [(String, String)]) -> some View {
        ForEach(recipes, id: \.1) { name, verb in
            Button(name) { _ = launcher.addRecipe(verb) }
        }
    }

    private func requirementRow(_ requirement: Requirement) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(requirement.name).font(.callout.weight(.medium)).lineLimit(1)
                Text("\(requirement.kind == .winetricks ? "Winetricks" : "Installer") · \(requirement.result.rawValue.capitalized)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .help(requirement.value)
            Spacer()
            Button(requirement.result == .pending ? "Install" : "Run Again") { launcher.install(requirement) }
                .disabled(!launcher.canConfigure || (requirement.kind == .winetricks && WineRuntime.winetricks == nil))
            Button {
                launcher.forgetRequirement(requirement)
            } label: {
                Image(systemName: "minus.circle")
            }
            .accessibilityLabel("Remove \(requirement.name) from list")
            .help("Remove from the list")
        }
    }
}

struct OperationStatus: View {
    let launcher: Launcher

    var body: some View {
        if launcher.isRunning {
            ProgressView().controlSize(.small)
                .accessibilityLabel(launcher.isInstallingWine ? "Wine is installing" : "Wine is running")
        }
        Text(launcher.winetricksProgress ?? launcher.status)
            .font(.callout)
            .foregroundStyle(launcher.failed ? Color.red : .secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        if let log = launcher.log {
            Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([log]) }
        }
        if launcher.isInstallingWine {
            Button("Cancel Install", action: launcher.cancelWineInstall)
        } else {
            Button("Stop Bottle", role: .destructive, action: launcher.stopBottle)
                .disabled(!launcher.canStop)
                .help("Force quit Windows apps and installers in this bottle.")
        }
    }
}
