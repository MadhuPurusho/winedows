# Wine Translator

Wine Translator is a native macOS launcher for Windows `.exe` files. It uses an existing Wine runtime and gives each bottle its own Windows drive and registry.

## Open and use the app

Download the disk image from [GitHub Releases](https://github.com/MadhuPurusho/winedows/releases) and drag **Wine Translator** into **Applications**. This preview is ad hoc signed and has no Apple notarization. [Apple’s guidance for opening apps](https://support.apple.com/en-us/102445)

Open Wine Translator, then use **Add Wine > Install Wine 11.23** for a first setup. The app fetches the publisher’s release and checks its SHA-256 before unpacking it. The runtime download is about 215 MiB. Wine 11.23 requires [Rosetta](https://support.apple.com/en-us/102527) on Apple silicon. [Wine 11.23 release](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23)

1. Choose or drop a Windows `.exe` file.
2. Select an existing bottle, or choose **New > Bottle for This EXE…** to give the program its own bottle.
3. Click **Run EXE**. Wine prepares the bottle on its first launch, which can take a moment.

The launcher saves EXE paths in the bottle you run them in. Use **Saved EXEs** to switch between previous programs. If you move an EXE, choose its new location and remove the old path from the saved list.

Run a program's installer and its dependencies in the same bottle. After installation, use the folder button beside the bottle to open its `C:` drive in Finder. Find the application under `Program Files` or `Program Files (x86)`, then choose its `.exe` in the launcher. Use **Show Log** to locate the latest run's log.

Use **Stop Bottle** to force quit a stuck app, dismiss a lingering error window, or interrupt an installer. It closes all Windows apps in the selected bottle, including any with unsaved work. A dependency install interrupted from the launcher is saved as **Stopped** in App Requirements.

## Switch Wine versions

Select a bottle and use **Wine Version** to choose an installed runtime. The choice is saved for that bottle and applies to EXEs, `winecfg`, and Winetricks. Choose **Default** to return to the launcher's usual runtime. Close all Windows apps in the bottle before switching versions.

The picker also looks beside that bottle's saved EXEs and in their `Wine Runtime` folders. Use **Add Wine > Choose Installed Version…** to register a Wine `.app` or a `wine` or `wine64` executable from another location. Added versions are available to other bottles too.

## Configure a bottle

- Use **Settings… > Wine Configuration…** to open `winecfg` for the selected bottle. Wine saves those changes in that bottle's registry.
- Use **Synchronization** to select **Default**, **eSync**, or **mSync**. Default disables both optional modes. Close all Windows programs in the bottle before changing this setting. eSync and mSync only take effect in builds that implement them. The Wine Devel 11.21 build used for the initial setup does not provide these modes. [mSync documentation](https://github.com/marzent/wine-msync)
- Under **App Requirements**, use **Add Requirement** to pick a .NET Framework or Visual C++ Redistributable version, type a recipe such as `vcrun2022`, or choose a local `.exe` or `.msi` dependency installer. Click **Install** beside the entry. The list and the latest run results are saved in the bottle. Removing a list entry leaves any installed files and settings in place.
- Winetricks recipes require a separate Winetricks installation, such as `brew install winetricks` with Homebrew. The launcher runs recipes with the selected Wine and bottle. [Winetricks documentation](https://github.com/Winetricks/winetricks)

The presets cover Winetricks’ .NET Framework 1.1 through 4.8 recipes and Visual C++ 6.0 through the 2015–2022 redistributable. For releases without a preset, open a Microsoft download link in the version menu and add the downloaded runtime with **Installer File**. For an app that specifically needs an older .NET Framework 4.x runtime, use a separate bottle because .NET Framework 4.x releases replace one another. [Microsoft .NET Framework version guidance](https://learn.microsoft.com/en-us/dotnet/framework/install/versions-and-dependencies)

Winetricks may download and run more than one installer for a recipe. The status shows when it is downloading, preparing a prerequisite, or running setup. Check for a Wine setup window when the downloads have finished. Winetricks reuses cached downloads on later attempts.

## Build from source

On an Apple silicon Mac with macOS 14 or later and Apple's Command Line Tools, run `./build.sh` to build the app under `build/`, or run `./package.sh` to produce a disk image and SHA-256 checksum. The app is signed ad hoc by default. To use a local Apple code signing identity, set `WINE_TRANSLATOR_SIGNING_IDENTITY` in your shell.

The disk image contains the launcher. Wine, Winetricks, and Windows dependencies are installed separately. For a manual Wine setup, get a macOS `.app` from the [Wine macOS releases](https://github.com/Gcenx/macOS_Wine_builds/releases) and choose it in the launcher. Check the package’s release notes for dependencies.

## Data and compatibility

The launcher stores runtime downloads, bottles, and logs under `~/Library/Application Support/Wine Translator`. Each `Prefix` folder contains Wine’s Windows files and settings. The neighboring `Bottle.json` stores saved EXE paths, synchronization settings, and requirements. These files stay outside the app bundle and release image. A bottle shares the permissions of your macOS user account. Run software from sources you trust.

Compatibility depends on the chosen Wine build and Windows program. Programs that require Windows drivers, some anti-cheat systems, or graphics features missing from Wine may fail. This version provides local launches and bottle management. It uses the selected runtime as provided, including any graphics and media support included with that runtime.
