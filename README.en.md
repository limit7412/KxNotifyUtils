<img src="docs/images/logo.svg" alt="KxNotifyUtils logo" width="96" height="96">

# KxNotifyUtils

[日本語](README.md) | English

KxNotifyUtils is a Windows background app that collects notifications from what it watches (**sources**) and relays them to a destination (**sinks**).

The sources are Windows desktop notifications, outage information for external services, and readings from the PC. The sink is the XSOverlay Notification API.
With it, you can read desktop notifications from Discord, your mail client and other apps inside the HMD during a VR session.

The app ships as a single file, `KxNotifyUtils.exe`.
There are no bundled DLLs and nothing to unzip. Put the exe anywhere and run it.
Settings, logs and the generated vrmanifest are written to `%APPDATA%\KxNotifyUtils\`.

There is also a Frame build (`kx-notify-utils`) that runs inside a Steam Frame.
See [Using it on a Steam Frame](#using-it-on-a-steam-frame) for how to install it.

## Features

- Reads Windows notifications and relays them to XSOverlay
- Detects outages of VRChat, YouTube, Steam and other services, and notifies you when their status changes (beta, disabled by default)
- Watches readings from the PC and notifies you of early signs of trouble, such as low memory or a hot GPU (beta, disabled by default)
- Changes the icon, display time, sound, volume, opacity and text formatting per app
- Stops relaying while you sleep (a time schedule, a sleep mode in the tray menu, and integration with the sleep mode of OyasumiVR)
- Starts with SteamVR and quits when SteamVR quits
- Lets you pause the relay, send a test notification and edit the settings from the tray
- Shows the most recently relayed notifications in a history window
- Adds a tab to the SteamVR dashboard where you can check the destination and recent notifications in VR (disabled by default, enabled in the settings)

## Requirements

- Windows 10 version 1703 or later (Windows 11 is the main target)
- XSOverlay build 667 or later
- SteamVR (the app also runs without it if you do not use the SteamVR integration)
- OyasumiVR 1.11.0 or later (only for the integration with its sleep mode)

## Getting started

1. Download `KxNotifyUtils.exe` from [Releases](https://github.com/limit7412/KxNotifyUtils/releases) and put it wherever you like.
2. Run the exe. An icon appears in the system tray.
3. Allow the app to access notifications in Windows Settings (the app opens the settings page on first launch).
4. Choose "Send test notification" in the tray menu. If the notification appears in XSOverlay, the setup is done.

On first launch the app registers itself for SteamVR auto-launch.
You can turn this on and off from the tray menu and from the SteamVR tab of the settings window.

For the detailed steps, see the [setup guide](docs/setup.en.md).
All settings are listed in the [configuration reference](docs/configuration.en.md).

## Using it on a Steam Frame

The Frame build is a separate executable named `kx-notify-utils` that runs in the background inside a Steam Frame (SteamOS on aarch64).
It relays notifications sent from the Windows build on your PC to XSOverlay on the Frame. Used on the Frame alone, without a PC, it also shows notifications from apps running on the Frame, the battery level, and outages of external services in XSOverlay.

There are two ways to install it, and both install the same thing.
If you use it together with the Windows build, "Install from the PC" takes less work because it also hands over the shared token.
If you use the Frame alone, use "Install from a terminal on the Frame".

### Install from the PC

You install from the Windows build, without opening a terminal on the Frame. Keep the PC and the Frame on the same LAN.

1. Enable Developer Mode in the Frame settings (Settings > System > Developer Mode).
2. The first time, open Settings > Developer > Pair new host on the Frame to start pairing.
3. Open "Install on Steam Frame…" in the tray menu of the Windows build and press "Install". A button on the Sinks tab of the settings window opens the same window.
4. The first time, approve the pairing request shown in the headset.

The installation is finished when all four steps in the window show "Done".
The Windows build creates the shared token, passes it to the Frame build and saves it in its own settings, so you do not have to copy it by hand.

The PC needs the OpenSSH client (`ssh` and `ssh-keygen`). Windows 10 and later include it by default.
This method does not verify the host key of the Frame, so on a LAN you do not trust, use "Install from a terminal on the Frame" below.

### Install from a terminal on the Frame

Open Konsole in the desktop mode of the Frame, or log in to the Frame over ssh, and run this one line.

```
curl -fsSL https://raw.githubusercontent.com/limit7412/KxNotifyUtils/master/packaging/get.sh | bash
```

`get.sh` downloads the latest stable release from GitHub Releases, puts the executable at `~/.local/bin/kx-notify-utils`, then registers and starts a systemd user unit.
It does not use sudo and writes nothing outside your home directory.
If the Frame build is already installed, it is replaced and restarted, so the same line also works as an update.

When it finishes, it prints the shared token.
If you use it together with the Windows build, open the settings window on the PC, enter this value in "Shared token of the Frame build" on the Sinks tab, and save.
If you use the Frame alone, you do not need to copy the token.

To choose a version or a token, pass options after `bash` with `-s --`.

```
... | bash -s -- --prerelease         install the newest version, including pre-releases
... | bash -s -- --version 0.3.0      install the given version
... | bash -s -- --token <token>      install with the given shared token
```

You can check the result with `~/.local/bin/kx-notify-utils status`.
The list of commands, the dashboard, updating and uninstalling are described in [Frame build](docs/frame.en.md).

## Known limitations

1. **The app needs access to notifications.**
   You have to allow it under Windows Settings > Privacy & security > Notifications.
   For an unpackaged app, the in-app permission request can fail. In that case, allow it manually on the settings page.

2. **Notifications that never reach the notification center cannot be relayed.**
   Notifications suppressed by Do Not Disturb (Focus Assist) or by the app's own notification settings may not be available.
   A typical case is a VR game that suppresses notifications through fullscreen optimizations. Add the apps you want relayed reliably to the priority list of Do Not Disturb.

3. **The only XSOverlay on another machine that you can send to is the one running inside a Steam Frame.**
   XSOverlay on the Frame accepts UDP from the LAN, so notifications from the PC can be sent to the Frame.
   XSOverlay on a PC accepts connections only from its own machine, so you cannot relay notifications from another PC.
   Notifications sent over UDP have no delivery confirmation, and the app icon is replaced with the default icon.
   Installing the Frame build on the Frame removes these two limitations ([Using it on a Steam Frame](#using-it-on-a-steam-frame)).

4. **The overall display style follows the XSOverlay settings.**
   This tool decides the icon, display time, height, opacity, sound and text.
   The position and font of notifications belong to XSOverlay.

5. **The app follows a moved executable automatically, but SteamVR may need a restart.**
   When you move the exe, the app regenerates the vrmanifest and registers it again on the next launch.
   If you move it while SteamVR is running, SteamVR learns the new path only after that registration, so auto-launch can fail once.

## Building

Run this on Windows.

```powershell
pwsh scripts/build.ps1
```

You need the C++ build tools of Visual Studio 2022 or later (`cmake` and `rc.exe`) and the Windows build of Crystal (MSVC toolchain).
The details, and how much can be verified on Linux, are in the [development guide](docs/development.en.md).

## Status server

The app does not read each service's status page for outage information. It reads a JSON file distributed by a status server.
The status server and its delivery path are defined in `status-server/`.
It is built and deployed separately from the app and is not part of the exe.
See [status-server/README.md](status-server/README.md) for its structure.

## License

The app is distributed under the MIT License.
The license notices of the software it depends on are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The same text is embedded in the executable and can be read from the About tab of the settings window.
