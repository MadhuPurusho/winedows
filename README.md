# Wine Translator

Wine Translator is a native macOS launcher for Windows `.exe` files. It uses an existing Wine runtime and gives each bottle its own Windows drive and registry.

## Open and use the app

Open `build/Wine Translator.app` in Finder. The launcher looks for Wine beside the launcher, in Applications, and in the standard Homebrew and MacPorts locations. Use **Choose…** on the Wine row to point it at a Wine app or its `wine` or `wine64` executable.

1. Choose or drop a Windows `.exe` file.
2. Select **Default**, or create a named bottle with **New…**.
3. Click **Run EXE**. Wine prepares the bottle on its first launch, which can take a moment.

Run a program's installer and its dependencies in the same bottle. After installation, use the folder button beside the bottle to open its `C:` drive in Finder. Find the application under `Program Files` or `Program Files (x86)`, then choose its `.exe` in the launcher. Use **Show Log** to locate the latest run's log.

## Build from source

On an Apple silicon Mac with macOS 14 or later and Apple's Command Line Tools, run `./build.sh` from the project directory. It creates a locally signed app under `build/`. The script also builds for Intel when run on an Intel Mac, but this version targets Apple silicon.

Wine is a separate runtime. For a fresh setup, get a macOS build from the [Wine macOS releases](https://github.com/Gcenx/macOS_Wine_builds/releases), extract its `.app` beside the launcher or in Applications, then choose it in the launcher. Intel Wine builds on Apple silicon require [Rosetta](https://support.apple.com/en-us/102527). Some release archives require GStreamer separately. Check the release notes for the build you select. The Wine 11.21 development archive includes it. [Wine 11.21 release notes](https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.21)

## Data and compatibility

The launcher stores bottles and their logs under `~/Library/Application Support/Wine Translator/Bottles`. Each `Prefix` folder contains Wine's Windows files and settings. A bottle shares the permissions of your macOS user account. Run software from sources you trust.

Compatibility depends on the chosen Wine build and Windows program. Programs that require Windows drivers, some anti-cheat systems, or graphics features missing from Wine may fail. This version provides local launches and bottle management. It uses the selected runtime as provided, including any graphics and media support included with that runtime.
