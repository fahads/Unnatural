# Unnatural

Apple thinks scrolling up should sometimes mean scrolling down.

I agree when I'm using a trackpad. I disagree when I'm using a mouse.

Unnatural is a tiny macOS menu bar app that lets you change your mind with one click.

🌐 Website: https://fahads.github.io/Unnatural/

⬇️ [Download Unnatural.dmg](https://github.com/fahads/Unnatural/releases/latest/download/Unnatural.dmg) — free, Apple Silicon, macOS 13+.

## Installation

1. [Download Unnatural.dmg](https://github.com/fahads/Unnatural/releases/latest/download/Unnatural.dmg).
2. Open the disk image.
3. Drag Unnatural into Applications.
4. Open Unnatural from Applications.

The current release is locally signed and has not been notarized by Apple, so macOS may ask if you trust it on first launch. If you trust the source, approve it via System Settings → Privacy & Security → Open Anyway. See the [website](https://fahads.github.io/Unnatural/) for details.

## Build from source

Requires Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/fahads/Unnatural.git
cd Unnatural
./install.sh
```

The installer builds Unnatural, installs it in ~/Applications, and launches it. No administrator privileges required.

If you're updating an existing installation, quit Unnatural first.

## Features

- One-click natural scrolling toggle
- Native macOS menu bar application
- Live scrolling direction changes
- Launch at login
- No Dock icon
- No third-party dependencies
- No telemetry or background network requests

## Usage

| Action | What happens |
| --- | --- |
| Menu bar icon — trackpad symbol | Natural scrolling is on. Left-click to turn it off. |
| Menu bar icon — mouse symbol | Natural scrolling is off. Left-click to turn it on. |
| Left-click | Toggle natural scrolling. |
| Right-click (or Ctrl+click) | Open the menu: status, Launch at Login, About Unnatural, Quit Unnatural. |
| Launch at Login | Start Unnatural automatically when you log in. |

## How it works

macOS has a single global natural-scrolling preference, shared by the trackpad and the mouse. Unnatural writes that `com.apple.swipescrolldirection` preference and calls the private `setSwipeScrollDirection` function from `PreferencePanesSupport.framework` so the change takes effect immediately, without logging out.

This is a system-wide toggle. It does not independently reverse individual input devices.

![Unnatural switching between natural and traditional scrolling](docs/demo.gif)

## Privacy

Unnatural makes no network requests, has no telemetry, and has no third-party dependencies. It reads and writes only the global natural-scrolling preference and uses Apple's `SMAppService` API for Launch at Login.

## Requirements

- macOS 13.0 or later (deployment target: macOS 13)
- Apple Silicon or Intel Mac
- Xcode Command Line Tools, to build from source

Tested on macOS 26.6.2 (Apple Silicon). Intel Macs have not yet been tested.

## Updating

```sh
cd Unnatural
git pull
./install.sh
```

Updating in place preserves your scrolling preference and, where possible, your Launch at Login registration.

## Uninstalling

```sh
./uninstall.sh          # confirms before removing
./uninstall.sh --yes    # noninteractive
```

The uninstaller verifies the bundle identifier before removing anything, refuses symbolic links and unrelated apps, and exits without changes if Unnatural is running — quit it first. Disable Launch at Login first (in Unnatural's menu, or afterwards under System Settings > General > Login Items). Uninstalling does not change your natural-scrolling preference.

Or manually: disable Launch at Login, quit Unnatural, and delete `~/Applications/Unnatural.app`.

## Building from source

```sh
./build.sh
```

This produces `build/Unnatural.app`, ad-hoc signed and verified. To use a specific SDK:

```sh
UNNATURAL_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ./build.sh
```

## Known limitations

- Uses a private macOS API (`setSwipeScrollDirection`), which is undocumented and may change or be removed by Apple in future macOS updates.
- Builds are locally ad-hoc signed and are not notarized by Apple; Gatekeeper may warn on first launch.
- Natural scrolling is a single system-wide setting, not per-device.

## License

MIT — see [LICENSE](LICENSE). Copyright 2026 Fahad Sami.
