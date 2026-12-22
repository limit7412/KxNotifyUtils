# Development guide

[日本語](development.md) | English

## Building (Windows)

You need the following.

- The C++ build tools of Visual Studio 2022 or later (with `cmake` and `rc.exe` on PATH)
- Crystal for Windows (the MSVC toolchain)

```powershell
pwsh scripts/build.ps1
```

This script, in order, fetches the shards, builds the shim's static library, compiles the resources and links the main program.
The result is the single file `KxNotifyUtils.exe`.

CI and releases call the same script.
All the composite action (`.github/actions/build-windows`) has is preparing MSVC and Crystal, calling this script and inspecting the resulting exe.
If the steps were written in two places, fixing only one would make the distributable and a local build diverge, and since it does not reproduce locally, nobody would notice (issue #20).

To embed a version, pass `-Version`.
If omitted, the defaults in `src/main.cr` and `res/kxnotifyutils.rc` are used.
When passed, the script rewrites `res/kxnotifyutils.rc`, compiles the resources and then restores the file.
The working tree is not left dirty.

```powershell
pwsh scripts/build.ps1 -Version 1.2.3
```

Below are the options the script passes that, if removed, let the build pass but break at the distribution destination.

`--static` is needed to make the distributable a single exe file.

Crystal's Windows distribution has both static versions (such as `lib/z.lib`) and import libraries (such as `lib/z-dynamic.lib`) of the dependency libraries.
The compiler first looks for names with `-static` appended under `--static` and `-dynamic` by default.
The distribution has no `-static` versions, so `--static` falls to the plain names, that is, the static versions.

Building without it produces an exe that requires `zlib1.dll` and `libcrypto-3-x64.dll`.
Locally Crystal copies those DLLs next to the exe, so it works, and only fails to start once the exe alone is distributed.

Removing `--no-debug` makes uing choose the debug version of libui-ng.
uing chooses between the release and debug versions of libui-ng by whether there is debug information, and Crystal emits debug information by default, so `--release` alone uses the debug version.

The shim's CRT is fixed to static (`/MT`).
The `ui.lib` distributed by uing is built with the static CRT, and without matching it, linking stops on a `RuntimeLibrary` mismatch.
The reason is written in "Changes from the specification" in `docs/architecture.en.md`.

`/SUBSYSTEM:WINDOWS` is needed to keep a console from opening.
Without it the exe becomes a console exe, and a console window remains on every start (issue #19).
The app resides in the tray and writes nothing to standard output, so nothing is lost.

Normally the entry point would also have to be changed here.
`/SUBSYSTEM:WINDOWS` makes the linker's default entry `wWinMainCRTStartup`, and linking stops without a `WinMain`.
Crystal specifies `/ENTRY:wmainCRTStartup` explicitly, so that does not happen.

Without a console, standard output and standard error are closed handles.
That is why the end of `src/main.cr` wraps the startup: an exception that escapes is written to the log file before exiting.

`openvr_api.dll` is not linked.
The one installed by SteamVR is found and loaded at run time.

## Versions and releases

The source of truth for the version is the tag.
The version written in the repository is the default for local builds and does not decide the version of a release.

- `VERSION` in `src/main.cr` is read from the environment variable `KXNOTIFYUTILS_VERSION`. If not passed, it is `0.1.0-dev`.
- The version information in `res/kxnotifyutils.rc` is rewritten in the workspace by the build composite action. It is not committed.

For tags, `X.Y.Z` is a stable release and `X.Y.Z-testN` is a prerelease.

### Prereleases (automatic)

Merging into `master` runs `.github/workflows/prerelease.yml`.
It takes `X.Y.(Z+1)`, one patch above the latest stable tag, as the next version, advances the N of `-testN`, creates the tag and creates a prerelease with the exe attached.

It does not create one for changes that do not change the content of the exe (specs, documentation, the workflow itself).
The list of paths used for the decision is in a comment in the workflow.

A prerelease that should raise the minor or major version is created by hand.

### Stable releases (manual)

Creating and publishing a release with the tag `X.Y.Z` on GitHub makes `.github/workflows/release.yml` build the exe and attach it.

When a prerelease is promoted to a full release, nothing runs, because the exe was already attached when it was published before the promotion.

### The zip for distribution

Releases and prereleases also have `KxNotifyUtils-<version>.zip` attached alongside the exe.
BOOTH distributes by attached files, so this zip is what is uploaded there.

Its content is the exe, `LICENSE.txt` and `THIRD-PARTY-NOTICES.md` placed under a `KxNotifyUtils/` folder.
It is created by `scripts/package.ps1`, and the same thing can be created locally with `pwsh scripts/package.ps1 -Version 1.2.3`.

The attachment of the exe alone is not removed.
The update check and the automatic update look for the `KxNotifyUtils.exe` attached to the release by name.

### Where the build steps live

CI, releases and prereleases all build with the composite action in `.github/actions/build-windows`.
Holding the steps separately leads to CI passing while the release fails, so they are kept in one place.

## Tests

### Unit tests

```
crystal spec
```

External boundaries are replaced with test implementations, so neither XSOverlay nor SteamVR nor Windows notifications are needed.
The replacement implementations are in `spec/support/fakes.cr`.

Only sending works against real sockets.
`spec/xsoverlay/transport_spec.cr` sets up a local WebSocket server and a UDP receiver, and checks that what was sent arrives and that it reconnects after a disconnection.

### Test harness for the shim

The shim is integrated into the main program as a static library, so a dedicated executable is used to run it alone.

```powershell
./shim/build/Release/shim_harness.exe            # shows the permission state and the list of notifications
./shim/build/Release/shim_harness.exe leak 10000 # repeats fetching and releasing
```

`leak` is used to check for missed releases.
Usage grows by the amount of the icon cache, and the point is to see that it does not keep growing otherwise.

With either usage, it first tries fetching from NVML once and shows the result.
On a PC with an NVIDIA GPU, the temperature, the three thresholds the driver returned (operating limit, slowdown, shutdown), the fan and the reasons the clock is being limited are shown.
What temperature the limit used by `gpu.thermal_margin` for calculating the margin comes to on your model can be checked from this output.
On a PC without an NVIDIA GPU it shows `Unavailable` and moves on to checking notifications.

## What can be checked on Linux

The main checks during development can also be done on Linux.

```
shards install
crystal tool format --check src spec
crystal spec
crystal build --cross-compile --target x86_64-pc-windows-msvc src/main.cr -o kx
```

The final cross-compile runs only the semantic analysis for Windows without linking.
Code that cannot run on Linux, such as the FFI declarations, the tray and the settings window, is also type-checked here.
No executable is produced, so checking behavior requires Windows.

CI also takes this two-stage structure.
The Linux job runs the format check, the unit tests and the cross-compile, and the Windows job does the actual build including the shim and runs the unit tests.

The Frame build is built by a third job on an arm runner (`ubuntu-24.04-arm`).
It builds with `scripts/build-frame.sh` (shards are fetched with `shards install --skip-postinstall`), and `scripts/verify-frame.sh` checks that it targets aarch64, that the only dynamic dependency is glibc, that the required glibc is 2.39 or lower, and that it can start and show its version.

OpenSSL is taken in statically, so the default location for finding certificate authority certificates embedded in the executable is that of the build environment (Ubuntu's `/usr/lib/ssl`).
SteamOS does not have this location, and as it is, every HTTPS connection fails with `unregistered scheme`.
On every start, if the default location does not exist, the Frame build looks for a certificate file in `/etc/ssl/certs/ca-certificates.crt` and elsewhere and puts it in the environment variable `SSL_CERT_FILE` (`src/runtime/ca_bundle.cr`).
If you have set `SSL_CERT_FILE` or `SSL_CERT_DIR` yourself, that is used.
It can also be built with the same script on a local x86_64 Linux, where the relay and the flow of `get.sh` can be tried.

```
scripts/build-frame.sh --output /tmp/kx-notify-utils
scripts/verify-frame.sh /tmp/kx-notify-utils
```

The dashboard screens can be checked without a real device by drawing them to PNG. On Linux this requires libcairo2 and fonts-noto-cjk.

```
crystal run scripts/preview_dashboard.cr -- /tmp/dashboard
```

It draws the scenes of both the Frame build and the PC build with the drawing backend of the OS it runs on: libcairo on Linux and GDI+ on Windows.
The screens are assembled the same way, so layout and whether text fits can be checked on either OS.
The actual glyphs and text widths of the PC build can only be known with GDI+, so the Windows CI runs this script and leaves the drawn PNGs as an artifact (`dashboard-preview`).
The PC build's screen is drawn at twice the pixels of the coordinates (2048×1280). At 1x, the outlines of text stretched in the dashboard were blurred.
The typefaces are listed in `dashboard.font_family_windows` in `locales`, separated by commas in the order to try. Typefaces not on the CI runner are skipped, so the glyphs in the artifact are not necessarily the same as in a user's environment.

`shards install` is set to be retried in CI.
The postinstall of uing fetches the static library of libui-ng from GitHub, and this fetch sometimes fails.
When it fails, shards prints only `Failed postinstall of uing on crystal run download.cr:` and leaves no reason, so the failure is hard to identify.
Deleting `lib` and fetching again makes it pass.

## What can only be checked on a real device

The following items cannot be checked without an environment that has SteamVR, XSOverlay and an HMD.

The first thing to check is the notification access permission.
The permission of `UserNotificationListener` is tied to the package identity, and with an unpackaged exe, `RequestAccessAsync` may keep returning `Denied`.
The specification also assumes this problem and directs the user to the Windows settings screen on failure (implemented).
However, the possibility remains that the app is not listed on the settings screen and the user cannot grant it by hand either.
Earlier implementations handle this differently: xsoverlay-notifier grants an identity with MSIX, and xs-notify depends on the result of `RequestAccessAsync` without packaging.
This point is tracked in [#6](https://github.com/limit7412/KxNotifyUtils/issues/6).

- **That notification access becomes `Allowed` as a standalone exe** (the central feature does not work unless this passes)
- That a test notification appears in XSOverlay, and that for real notifications the title, body and icon are as expected
- That the relay recovers when XSOverlay is killed and restarted, and that notifications during the disconnection are discarded
- That a test notification with the transport set to UDP appears in XSOverlay on the PC
- That a test notification with the destination set to the Steam Frame appears in XSOverlay on the Frame
- That the `HMD:` line in the log shows `Steam Frame: true` when a Steam Frame is connected (which item of the HMD's names contains `deckard` has not been checked)
- That the Frame build can be installed with `get.sh`, and that the unit is registered with `systemctl --user` and the resident process starts (locally only the flow was checked with systemctl replaced)
- That the Frame build connects to XSOverlay (127.0.0.1:42070), and that notifications relayed from the PC build appear with icons in XSOverlay on the Frame
- That the Frame build can announce itself over mDNS (on the Frame another program is already using mDNS port 5353. If it cannot be shared, the app runs without announcing itself and the PC build connects to `frame.local`), and that the PC build finds it
- That the PC build switches from the relay to UDP when XSOverlay on the Frame is stopped
- That the Frame build's automatic update replaces the executable and the resident process restarts on the new version
- "Check for updates" and "Update now" under "About" in the Frame build's dashboard. What has not been checked is the following
  - That another unit can be started with `systemd-run --user` from inside the resident unit
  - That the fetched executable can be trial-started with `version` (checked locally with an x86_64 shell script)
  - That the stage appears in the "Status" row while an update is in progress (this relies on the second item of `/proc/<pid>/cmdline` being `update`)
- That the Frame build is installed from "Install on Steam Frame…" in the tray menu. What has not been checked is the following
  - That the Devkit service on the Frame answers `/login-name` and `/register` as sdev implements them
  - That no console window appears when `ssh-keygen.exe` and `ssh.exe` are started (starting them and reading the output are checked by a spec in the Windows CI)
  - That `systemctl --user` works in a session entered through ssh
- That the Frame build's battery notification appears. It has not been checked that the Frame's `/sys/class/power_supply` has an entry whose type is Battery and whose scope is not Device
- That the Frame build's dashboard tab appears in SteamVR and is redrawn when the state changes. The location `/opt/steamvr/bin/linuxarm64/libopenvr_api.so` and IVROverlay_028 are the values KxFrameControllerManager uses on a real device
- That the Frame build does not show outage detection notifications while the PC build is connected to the relay, and shows them once it disconnects
- That the Frame build can read desktop notifications. Locally, with a dbus-daemon set up, it was checked up to notifications being sent in XSOverlay's format, both when serving as the service that receives notifications and when reading by monitoring the bus. What has not been checked is the following
  - That the resident process on the Frame (a systemd user unit) can connect to the session bus. If `DBUS_SESSION_BUS_ADDRESS` is not passed, `$XDG_RUNTIME_DIR/bus` is used
  - That the SteamOS bus (dbus-broker) accepts `BecomeMonitor`. What was tried locally is dbus-daemon
  - That Gaming Mode has no service receiving notifications and the Frame build can own the name
  - That when switching to Desktop Mode, Plasma takes the name, the Frame build moves to monitoring, and Plasma's notification display does not change. If Plasma does not come to take the name by replacement, the Frame build keeps the name and desktop notifications stop being displayed. In that case, set `desktop.serve` to `false`
  - That the apps used on the Frame (a browser, a Discord client and so on) send notifications through this route. Flatpak apps go through the portal and do not send notifications if there is no portal implementation
- That the Frame build's filter, per-app rules, pausing while asleep and pause work as changed from the dashboard (the relay processing is shared with the Windows build and has specs)
- That the PC build's dashboard tab appears in SteamVR and is redrawn when the state changes. What has not been checked is the following
  - That `CreateDashboardOverlay` works while initialized with `VRApplication_Background` (the Frame build creates it with the same type)
  - That the tab does not remain when the app exits along with SteamVR
  - That pixels drawn with GDI+ (the PNGs are checked in the Windows CI) are seen in SteamVR with their colors and orientation preserved
  - That the screen passed as a Direct3D 11 texture appears in SteamVR and does not flicker when redrawn (reading and writing the texture are checked by a spec in the Windows CI. Whether `SetOverlayTexture` accepts it can only be known in SteamVR. When it is not accepted, `SetOverlayTexture が失敗した` is left in the log and the app falls back to passing the pixels as they are)
  - That the bell icon appears in the list of tabs
- That the dashboard's settings page can be operated with the laser (both the Frame build and the PC build). Reading the pressed position is checked only by specs that use stand-in functions for SteamVR. What has not been checked is the following
  - That `SetOverlayInputMethod` (Mouse) and `SetOverlayMouseScale` work on the dashboard tab and `VREvent_MouseButtonUp` reaches `PollNextOverlayEvent` (KxFrameControllerManager uses the same procedure on a real Frame)
  - That the pressed position and the place that reacts match. The vertical axis is flipped on the assumption that coordinates arrive with the bottom left of the texture as the origin (according to a note in openvr.h). If it reacts upside down, this assumption is wrong
  - That on the PC build the coordinates in the event are read from the right position. `VREvent_t` on Windows is not packed to a 4-byte boundary, so the coordinates are read from byte 16 (byte 12 on the Frame build). This position was derived from the struct definition and has not been checked on a real device
  - That on the PC build, reading per-overlay events does not cause the `VREvent_Quit` read by the SteamVR integration to be missed
  - That on the Frame build, the relay and the notification sources switch without restarting after the settings are saved
- That text can be typed from the SteamVR keyboard on the dashboard's settings page (both the Frame build and the PC build). The call and reading the result are checked only by specs that use stand-in functions for SteamVR. What has not been checked is the following
  - That `ShowKeyboardForOverlay` works from the dashboard tab and the keyboard appears. The order of the arguments was taken from `IVROverlay_028` in openvr_capi.h. When it could not be shown, `ShowKeyboardForOverlay が失敗した` is left in the log
  - That `VREvent_KeyboardDone` (1202) reaches the per-overlay events when Done is pressed, and the typed text can be read with `GetKeyboardText`. No flags are set (setting `KeyboardFlag_Minimal` makes it per-character events and SteamVR does not accumulate the text)
  - Whether Japanese can be typed. The characters that can be typed depend on the layout of the SteamVR keyboard
  - That a line break goes in for a field where line breaks can be typed (the app_id targets of the filter)
  - That the keyboard appears with the same procedure on the Frame's SteamVR too
- That the dashboard's legal notices field (the About tab of the PC build) can be scrolled with a stick or touchpad. Scrolling with the buttons at the right edge of the field is the same procedure as pressing with the laser, so it can be used regardless of this. What has not been checked is the following
  - That setting `VROverlayFlags_SendVRDiscreteScrollEvents` (1 << 6) with `SetOverlayFlag` makes `VREvent_ScrollDiscrete` (305) reach the per-overlay events. The values were taken from openvr_capi.h
  - The scroll direction. A positive ydelta of `VREvent_Scroll_t` is read as scrolling up (back). If it is the opposite, it moves opposite to the direction the stick is tilted
  - That the number of lines moved per notch (3 lines) neither scrolls too much nor too little
  - That setting the flag does not change the other operations of the dashboard (pressing with the laser, the keyboard)
- That the dashboard's legal notices field (the About tab of the PC build) can be scrolled by grabbing with the trigger. Pulling the trigger on the text of the field and moving the laser up or down while holding it scrolls the field by the number of lines moved. The calculation of the amount scrolled by grabbing is checked only by specs that use stand-in functions for SteamVR. What has not been checked is the following
  - That `VREvent_MouseButtonDown` (301) when the trigger is pulled, and `VREvent_MouseMove` (300) while moving with it held, reach the per-overlay events. The values were taken from openvr_capi.h
  - The scroll direction. Moving the laser up moves the text up too, bringing later lines into view. It is the same direction as scrolling a smartphone screen with a finger
  - That shaking of the laser does not make the field go back and forth one line at a time unintentionally. Moving half a line from the grabbed position scrolls one line
  - That `VREvent_MouseLeave` (304) arrives when the laser leaves the tab, and the field is let go. If it does not arrive, the field keeps moving after the trigger is released and the laser comes back, until the next pull
  - That when the field is grabbed and released, the button at the released position is not pressed
- That when the text of the legal notices field is grabbed and the trigger is released while moving, the field keeps moving by inertia and stops. The inertia calculation is checked only by specs. What has not been checked is the following
  - How the speed at release is measured. It is derived from the distance moved in the 120 milliseconds just before release. That the laser does not jump from the motion of the finger releasing the trigger and move the field in an unintended direction
  - The strength of the inertia. The number of lines it advances after release is the speed at release (lines/second) multiplied by 0.35. That it neither scrolls too much nor too little
  - How it looks while moving by inertia. The field moves in units of lines, so as it slows it moves one line at a time with pauses in between
  - That pulling the trigger while it is moving by inertia stops it on the spot
- That the thumb of the legal notices field can be grabbed with the trigger and moved. The grabbable width is the width of the same column as the scroll buttons at the right edge. Pulling where there is no thumb moves the center of the thumb there. The thumb stops at the released position and has no inertia. What has not been checked is the following
  - That the thin thumb can be grabbed with the laser without strain
  - That the screen does not flicker from redrawing while the thumb is being moved
- That it auto-launches when SteamVR starts and exits together when SteamVR exits
- **That SteamVR does not start when the app is launched manually while SteamVR is not running** (issue #12)
- That registration and the linkage to exit work through the 60-second retry even when launched manually before SteamVR
- That `IVRApplications` calls and receiving `VREvent_Quit` work even when initialized as Background
- That the vrmanifest is recreated when the executable is moved, and it starts from the new path at the next SteamVR start
- That the settings window and the tray work at the same time, and that polling does not stop while the menu is being operated
- That when a notification is received with the notification history window open, a row is added to the list and the selection and full text of the selected notification are kept
- That the tray icon is registered again after Explorer is restarted
- The coefficient for the display height and how icons look
- That on a PC with an NVIDIA GPU, the NVML thresholds appear in the log and the GPU temperature rule alerts (check by loosening the threshold)

The height coefficients are in `HEIGHT_PER_CHAR` and others in `Notify::TemplateMessageBuilder`.
They are provisional values meant to be adjusted after seeing the actual display.

## Status server

`status-server/` has checks and deployment separate from the main program.
`crystal spec` and the format check at the repository root do not cover it, so when you touch it, run "手元で検査する" in `status-server/README.md`.
To check a change to the status server from the exe, switch the feed to dev in the settings window of a prerelease or a local build (`sources.service_status` in `docs/configuration.en.md`).
In CI, `status-server-backend-ci.yml` and `status-server-infra-ci.yml` run only for changes that touch `status-server/`.
Merging into `master` deploys to `prod`. To `dev`, deploy by hand by specifying a branch before merging. The flow is in `status-server/docs/release.md`.

## Regenerating the icons

The generated tray and executable icons are included in the repository.
To regenerate them, run the following.

```
python3 tools/generate_icon.py
```

Two files are produced, `res/kxnotifyutils.ico` and `res/kxnotifyutils-test.ico`.
The latter has the background and mark colors swapped and is embedded in prereleases whose version name has `-test`.
Which one to embed is decided by `scripts/build.ps1` from the value of `-Version`.
The dashboard tab icon is drawn at run time, so when changing the shape, also update the numbers in `src/dashboard/icon.cr`.

It assembles a PNG without using external libraries and writes it out as an ICO with a PNG-format entry.
