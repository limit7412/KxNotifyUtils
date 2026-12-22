# Frame build

[日本語](frame.md) | English

The Frame build is the KxNotifyUtils that runs in the background inside a Steam Frame (aarch64 SteamOS).
It is a separate executable from the Windows build, named `kx-notify-utils`.

The Frame build delivers notifications in the same flow as the Windows build, also when the Frame is used on its own without a PC.
It has the following features.

- **Relaying notifications inside the Frame**: Notifications of apps running on the Frame, the battery level of the Frame itself, and service status are shown in XSOverlay on the Frame.
- **Settings for how notifications are shown**: The filter, notification defaults, per-app rules and the pause while sleeping have the same items as the Windows build.
- **Relay from the PC build**: Notifications arriving from the Windows build on the PC are passed over WebSocket to XSOverlay running inside the Frame.
- **Dashboard**: A tab in the SteamVR dashboard shows the state and recent notifications and lets you change the settings.

It corresponds to the Windows build as follows.

| | Windows build | Frame build |
| --- | --- | --- |
| App notifications | Windows notifications (WinRT) | Desktop notifications (D-Bus) |
| State of the device | System health (memory, GPU) | Battery level |
| Service status | Yes | Yes (left to the PC build while the PC build is connected) |
| Filter, notification defaults, per-app rules | Yes | Yes (same items) |
| Pause while sleeping | Schedule, manual, OyasumiVR | Schedule, manual |
| Sink | XSOverlay on the PC or the Frame | XSOverlay on the Frame |
| Screen for changing settings | Settings window, dashboard | Dashboard |
| Pause and sleep mode | Tray, dashboard | Dashboard |
| Notification history | History window, dashboard | Dashboard (the latest 6) |

The sections below about the relay from the PC build apply when the Frame is used connected to a PC. Skip them if you use the Frame on its own.

Notifications can be sent to XSOverlay on the Frame over UDP without installing the Frame build ([setup guide](setup.en.md#sending-to-xsoverlay-inside-a-steam-frame)).
Installing the Frame build changes the following.

| | Without the Frame build (UDP) | With the Frame build (relay) |
| --- | --- | --- |
| Whether it arrived | Unknown from the PC | The relay is used only while XSOverlay on the Frame is running. When it stops, sending falls back to UDP |
| App icons | Replaced by the default icon | Shown as they are |
| How the Frame is found | Resolving the name `frame.local` | The Frame build announces itself on the LAN and the PC build looks for it |
| XSOverlay API | Legacy UDP | Current WebSocket |

## Installing

There are two ways to install: from the screen of the PC build, or by running one line in a terminal on the Frame.
Both install the same thing.

### Installing from the PC build

You can install from the tray menu or the settings window of the PC build, without opening a terminal on the Frame.

1. Enable Developer Mode in the Frame settings (Settings > System > Developer Mode).
2. The first time, open Settings > Developer > Pair new host on the Frame and start pairing.
3. Open "Install on Steam Frame…" in the tray menu of the PC build or in the Sinks tab of the settings window, and press "Install".
4. The first time, approve the pairing confirmation shown in the headset.

The settings in the SteamVR dashboard have the same button. Pressing it opens the installation screen on the PC desktop.

The window shows four stages.

| Stage | What it does |
| --- | --- |
| Find the Steam Frame | Asks the Frame's developer mode service (port 32000) and obtains the login name |
| Pair | Registers the PC's public key on the Frame. Does nothing if already done |
| Install the Frame build | Logs in to the Frame over ssh and runs the `get.sh` below with the same version as the PC build |
| Save the shared token | Saves the token passed to the Frame build and the Frame's host in the PC build's settings |

The PC build creates the shared token and passes it to the Frame build, so you do not need to copy it by hand.
If the PC build's settings already have a token, it is reused.

Pairing uses the same mechanism and the same key as Valve's SteamOS Devkit Client.
The key is at `%LOCALAPPDATA%\steamos-devkit\steamos-devkit\devkit_rsa` and is created if missing.
On a Frame already paired with SteamOS Devkit Client, no approval is requested.

The PC needs the OpenSSH client (`ssh` and `ssh-keygen`). It is included in Windows 10 and later.
The Frame's host key is not verified. The host key changes when the Frame is reset and its IP address changes too, and SteamOS Devkit Client does not verify it either.
If a device on the same LAN impersonates the Frame, the shared token could be handed to it. On a LAN you do not trust, use the one line below.

"Uninstall" removes the unit and the executable on the Frame.
The settings file and logs on the Frame, the registration of the pairing key and the shared token of the PC build are kept.

If it does not work, run the one line shown at the bottom of the window in a terminal on the Frame.

### Installing from a terminal on the Frame

Open Konsole in the Frame's desktop mode, or log in over ssh, and run the following.

```
curl -fsSL https://raw.githubusercontent.com/limit7412/KxNotifyUtils/master/packaging/get.sh | bash
```

`get.sh` downloads the distribution tar.gz from GitHub Releases, places the executable at `~/.local/bin/kx-notify-utils`, and registers and starts a systemd user unit.
It does not use sudo and writes nothing outside your home directory.
If the tool is already installed, it is replaced and restarted, so the same line also works for updating.

When it finishes, the shared token is displayed.
Open the settings window of the PC build, enter this value in "Shared token of the Frame build" in the Sinks tab and save.
Until the token is entered, the PC build does not use the relay and sends over UDP.

Options are passed after `bash` with `-s --` in between.

```
... | bash -s -- --prerelease         install the newest version including prereleases
... | bash -s -- --version 0.1.0      install a specific version
... | bash -s -- --token <token>      install with a specific shared token
```

## Commands

| Command | What it does |
| --- | --- |
| `kx-notify-utils status` | Shows the version, the state of the unit, the relay port, and whether XSOverlay can be reached |
| `kx-notify-utils token` | Shows the shared token |
| `kx-notify-utils token --reset` | Recreates the shared token and restarts the service. The PC build's settings need to be changed as well |
| `kx-notify-utils update` | Replaces the executable and restarts the service if there is a new version |
| `kx-notify-utils start` | Starts the service. Use it to bring back a service that was quit from the dashboard or whose autostart is off. It also brings back a tab removed with "Close" on the icon |
| `kx-notify-utils stop` | Stops the service. The autostart setting is not changed |
| `kx-notify-utils autostart` | Shows whether autostart is on. Add `on` or `off` to switch it |
| `kx-notify-utils uninstall` | Stops and removes the unit. The executable and the settings file are kept |
| `kx-notify-utils version` | Shows the version |

`run` is the service itself and is called by the systemd unit.

## Autostart, starting and quitting

`install` registers the service as a systemd user unit and enables autostart. The service starts when you boot the Frame and log in.

Autostart is switched in either of the following ways. Switching it neither stops nor starts the service that is currently running.

- "Start when the Frame starts" under "General" in the settings screen of the dashboard
- `kx-notify-utils autostart on` and `kx-notify-utils autostart off`

The autostart state is exactly whether the systemd unit is enabled. It is not stored in the settings file.
The automatic update timer keeps running even when autostart is off. An update while the service is not running only replaces the executable and does not start the service.

To quit the service, press "Quit KxNotifyUtils" under "General" in the settings screen twice in a row, or run `kx-notify-utils stop`.
A service that was quit comes back in any of the following ways.

- Reboot the Frame (when autostart is on)
- Choose KxNotifyUtils from "Launch program" in the VR menu
- Run `kx-notify-utils start`

To appear in the "Launch program" list, `install` places `~/.local/share/applications/kx-notify-utils.desktop`.
Choosing it runs `kx-notify-utils start`. Nothing happens if the service is already running and the tab is shown. `uninstall` deletes this file too.

### Closing the tab

Pointing at the KxNotifyUtils icon in the row at the bottom of the dashboard shows a "Close" button.
Pressing it removes the tab, which does not appear again until SteamVR next starts. This is the same behavior as "Close" in KxFrameControllerManager.

"Close" does not quit the service. Only the tab goes away, and notifications keep being relayed. To stop notifications too, use "Quit KxNotifyUtils" in the settings screen.
A removed tab comes back when SteamVR is restarted. To bring it back right away, choose KxNotifyUtils from "Launch program" or run `kx-notify-utils start`.

The record kept while closed is at `~/.local/state/KxNotifyUtils/standby.json`.

## How the relay works

XSOverlay on the Frame accepts WebSocket connections only from the Frame itself (127.0.0.1).
The Frame build opens another port for the LAN (24207 by default) and passes messages arriving from the PC build to port 42070 of XSOverlay.

The default port is kept away from the ports XSOverlay uses.
XSOverlay on the Frame (verified with the Build 1.0.724 beta) listens on TCP 42071 on 127.0.0.1 for its UI, in addition to UDP 42069 and WebSocket 42070.
Earlier versions of the Frame build used 42071 as the relay default and could not listen while XSOverlay was running.
If `"port": 42071` remains in the settings file, it is read as 24207. `frame_relay_port` of the PC build is read the same way.

The service does not quit even when another program is using the port and it cannot listen.
Notifications inside the Frame and the dashboard tab work without the relay, so they keep running.
Listening is retried every 30 seconds, and the relay starts once the port is free. Meanwhile, the PC build sends notifications to the Frame over UDP.

Since the port is open to the LAN, who and what is accepted is restricted as follows.

- The shared token is checked on connection. Connections that do not match are refused with 401.
- Only sending a notification (`SendNotification`) and querying XSOverlay's information (`RequestPlatformInformation`) are passed on. The XSOverlay API also has layout switching and media controls, but those are dropped.
- At most 4 connections are accepted at a time.

While XSOverlay cannot be reached, connections from the PC build are refused with 503.
Accepting the connection and discarding the notifications would make them show as "Sent" in the PC build's notification history.
A refused PC build treats the relay as unavailable and sends over UDP.

The shared token does not encrypt the traffic.
Anyone on the same LAN who can read the traffic can see the token.
What it prevents is only other devices on the LAN showing notifications without knowing the token.

## Notifications inside the Frame

The Frame build has three sources.
Notifications from every source are processed in the order filter, per-app rules, formatting, and sent to XSOverlay on the Frame.
This flow is the same as in the Windows build, and the settings items and their meanings are the same too ([configuration reference](configuration.en.md)).

### Desktop notifications

Notifications issued by apps running on the Frame are relayed. This corresponds to the Windows build relaying Windows notifications.
Linux apps send notifications to a D-Bus service called `org.freedesktop.Notifications`. The Frame build receives them from the session bus.

How they are received depends on whether another such service exists.

| | Another service exists | None exists |
| --- | --- | --- |
| Situation | Desktop mode (Plasma receives them) | Game mode |
| What the Frame build does | Reads copies of the notifications sent, by monitoring the bus (`BecomeMonitor`) | Acts as the service itself and receives the notifications |
| Display of notifications | Plasma shows them as before | They appear only in XSOverlay |

Without a service, some apps query the capabilities before sending and give up (Chromium and Electron apps). The Frame build therefore stands in when there is none.
The service name is held with the setting that yields it when another service comes to take it. After yielding, the Frame build moves to monitoring, and takes the name back when that service goes away.
If you do not want it to stand in, set `desktop.serve` to `false`. In that case it only monitors.

The desktop that XSOverlay shows inside VR (a nested Plasma) has its own session bus. Notifications of apps running in it (a browser, for example) do not flow to the user's session bus.
The Frame build reads this bus too, by monitoring. In the nested desktop Plasma shows the notifications, so the Frame build never acts as the service on this bus.
The location of the bus changes on every start (`/tmp/dbus-XXXXXXXXXX`). So every 15 seconds, among the processes of the same user, it looks for those named `plasmashell` and those whose `XDG_RUNTIME_DIR` ends with `nested_plasma`, and reads the location from the environment variable `DBUS_SESSION_BUS_ADDRESS`. After the desktop is opened, it takes up to 15 seconds before notifications can be read.
To keep it from reading this bus, set `desktop.nested` to `false`.

Whether a notification arrived can be checked in the log with `log_level` set to `debug`. For each one, the app identifier and the bus it flowed on (`session` for the user's session bus, the socket path for the nested desktop) are recorded. The title and body are not recorded.

The app identifier (the value `match_app_id` of the filter and per-app rules looks at) is the `desktop-entry` attached to the notification (the name of the app's `.desktop` file). For notifications without one, the app name is used.
The identifiers that actually arrived can be checked under the observed apps in the "Per-app rules" tab of the dashboard.

Markup tags in the body (`<b>` and so on) are removed, leaving only the text.
An icon is shown when the notification has the image itself (`image-data`) or a PNG file attached. Notifications with only an icon name get the default icon.
A notification that replaces the same ID with an unchanged title and body is not shown, because progress notifications are resent many times with the same text.

### Battery

The level of the Frame itself is read every 60 seconds, and you are notified once when it falls to 20% or below while discharging and once when it falls to 10% or below.
It is not repeated while in the same stage. After charging starts, or the level returns to 5 points above the threshold, you are notified again the next time it falls.
The level is read from `/sys/class/power_supply`. The PC cannot know this value, so the Frame build issues it even while the PC build is connected.

The app identifier of the battery notification is `kxnotifyutils.battery`. Writing this value in a per-app rule lets you set the sound and display time of battery notifications alone.
The display time is made 5 seconds even when the setting is shorter. With the default display time (1 second) it is easy to miss, and missing it means the power goes out during use.

### Service status

It is disabled by default. To use it, enable it in the "Sources" tab of the dashboard, or set `service_status.enabled` to true in `frame.json`.
Once enabled, it reads the same feed as `sources.service_status` of the Windows build and notifies under the same conditions.
The monitored services and the fetch interval can be changed with the same items as the Windows build.

The PC build issues the same notifications, so while the PC build is connected to the relay it is left to the PC build and the Frame build does not issue them. If both did, the same notice would be seen twice.
The feed keeps being read while it is delegated, so that changes up to that point are not all reported at once right after the PC build disconnects.

### Notifications while stopped

While paused, and while the pause while sleeping is in effect, notifications inside the Frame are not shown.
Notifications arriving in the meantime are discarded. They are not shown together on resuming.
Notifications while XSOverlay on the Frame cannot be reached are discarded too.

Notifications relayed from the PC build are not stopped by these two. The PC build decides with its own settings whether to hold them back before sending.

## Dashboard

While SteamVR is running, a "KxNotifyUtils" tab is shown in the dashboard.
The first page is the status page, where you can see the following.

- Whether XSOverlay on the Frame can be reached
- Whether notifications inside the Frame are being shown or stopped (pause, pause while sleeping)
- The number of PC builds connected to the relay. When it cannot listen on the relay port, "Cannot listen on port 24207" is shown in red
- The battery level of the Frame itself
- The latest 6 notifications. Notifications inside the Frame are shown with the name of the app that issued them, and those relayed from the PC build with "PC". Notifications XSOverlay did not accept have their name in red

Pressing a row with the laser moves to the page for that notification, which shows the whole title and body with wrapping. "Back" returns to the list. A body that does not fit on one screen is paged with `<` and `>` at the bottom left.
The body of a notification relayed from the PC build is what was in the relay message (after truncation by the PC build).

Recent notifications are kept in memory only and are lost when the service restarts.
Notification bodies are not kept in the log or in any file.

![The dashboard tab](images/frame-dashboard.png)

The image was drawn with `scripts/preview_dashboard.cr` and is not a screen from a real device.

### Changing settings from the dashboard

Pressing "Settings" at the top right of the status page with the laser moves to the settings page. "Back" returns to the status page.
The Frame has no settings window, so this is the only screen for changing settings.
The order and names of the tabs match the settings window of the PC build, and items of the same kind are in the tab of the same name.

| Tab | Items | Items in the settings file |
| --- | --- | --- |
| General | Log level, language, whether to update automatically, the channel to follow, autostart on/off, quitting the service | `log_level`, `language`, `update` (autostart and quitting are not stored in the settings file) |
| Pause while sleeping | Schedule, how long manual sleep mode lasts | `sleep` |
| Sources | Desktop notifications, battery, service status | `desktop`, `battery`, `service_status` |
| Sinks | WebSocket port of XSOverlay | `xsoverlay` |
| Relay from the PC | Whether to accept notifications from the PC build, whether to be discoverable automatically from the PC build, the prefix added to the title of notifications from the PC build | `relay.enabled`, `relay.advertise`, `relay.title_prefix` |
| Notification defaults | Display time, body length, title template, icon, opacity, volume, sound | `defaults` |
| Per-app rules | Filter, adding and reordering rules, per-rule overrides | `filter`, `rules` |
| About | Version, update status, "Check for updates", "Update now" | |
| Actions | Relay notifications (pause), sleep mode | |

The contents of "Notification defaults" and "Per-app rules" are the same as the tabs of the same name in the PC build's dashboard.
The tabs the PC build has and the Frame build lacks are "System health" and "SteamVR". The former is a source that reads Windows measurements, and the latter handles registration for SteamVR auto-launch. Neither has a target on the Frame.
"Relay from the PC" is a tab only the Frame build has.

Rows are operated the same way as in the PC build's dashboard. A checkbox toggles each time its row is pressed, and a number is moved with `−` and `+` or typed with the keyboard after pressing the value. Pressing a text field brings up the keyboard.

A pressed value only goes into a draft and does not change the behavior. Pressing "Save" at the bottom right validates the draft, writes it to the settings file, and applies it without restarting the service. This is the same flow as the settings window of the PC build.
While there are unsaved changes, the "Save" button is colored. Pressing "Back" in that state only warns the first time and does not go back. Pressing it once more discards the changes and goes back.
"Send test notification" sends one notification with the notification defaults being edited, without saving.
The two battery thresholds move only within the range that keeps the second smaller than the first. A value typed with the keyboard is also clamped to this range.

The two items in the "Actions" tab take effect when pressed, without waiting for a save. They are not written to the settings file and revert when the service restarts.
Sleep mode lasts until the next end time when the schedule is enabled, and for the configured duration when it is not. It behaves the same as the action in the tray of the Windows build.

How a change is applied depends on the item.

- The filter, notification defaults, per-app rules and the pause while sleeping are used from the next notification.
- Changing `relay.enabled` restarts the relay, so connected PC builds are disconnected once. After it is turned back on, the PC builds reconnect by themselves.
- The title prefix is used from the next notification from the PC build. The connection to the PC build is not dropped.
- Changing a battery item restarts the evaluation of the level from the beginning. If the level is already below a new threshold, you are notified the next time the level is read.
- The desktop notification source is recreated only when its items are changed.
- For service status, a change while it stays enabled only swaps the settings and carries over the state seen so far. Switching between enabled and disabled recreates it.
- Changing the XSOverlay port reconnects to XSOverlay.
- The language is used from the next start of the service.
- The two update items are used from the next time the timer checks for an update.

The relay port, the shared token, and enabling or disabling the dashboard itself are not on the screen.
A mistaken press could make the PC build unable to connect, or leave no way back from the screen. Change these in the settings file.

Turning on `relay.enabled` with an empty shared token does not start the relay. The reason is logged and the service continues.

The PC build shows a tab built the same way. Building the screen, the procedure for showing it in SteamVR, the parts of the settings screen and the notification tab are shared (see [Architecture](architecture.en.md)).

The screen passes pixels drawn with libcairo to SteamVR. libcairo and `libopenvr_api.so` are the ones on the Frame, loaded at runtime.
If either is not found, only the tab is not shown, and the relay and notifications continue.
While SteamVR is not running, it reconnects every 30 seconds. It does not start SteamVR.

## How the PC build finds the Frame

The Frame build announces the service `_kxnotifyutils._tcp.local` over mDNS, and the PC build queries it to obtain the Frame's IP address and port.
There is no need to write an IP address in the settings, and it follows changes in the router's assignment.

When the Frame is not found over mDNS, the PC build connects to `frame_host` (`frame.local` by default) and `frame_relay_port` in its settings.
When the Frame build could not open port 5353 (another program is using it without allowing sharing), it runs only the relay without announcing itself, so this route is used.

When a connection to a discovered relay fails, the next attempt also connects to the configured host.
With several Frames on the same LAN, the relay of another Frame may answer first.
That relay has a different token and refuses the connection. If your own Frame is written in `frame_host`, the PC build connects to it.

The relay accepts messages up to 1 MiB.
When a large PNG is specified as the icon and a notification exceeds this, the PC build sends it without the icon.

## Updating

Both automatic and manual updates are done by the same `kx-notify-utils update`.
If there is a new version, it is downloaded, its SHA-256 is checked, and the downloaded file is test-run with `version`.
If that passes, the executable is replaced and the service is restarted. If the test run fails, the downloaded file is discarded and the current version is kept.

### Automatic updates

A systemd timer calls `kx-notify-utils update --auto` every 6 hours.
To turn it off, uncheck "Update automatically" under "General" in the dashboard settings and save. In the settings file it is `update.auto_update`.
The timer is not stopped. When it fires, it looks at the setting and ends without doing anything.

### Manual updates

"About" in the dashboard settings shows the update status and two buttons.

- **Check for updates**: Checks whether there is a new version. It does not replace anything. The result appears in the status row.
- **Update now**: Replaces the executable and restarts the service if there is a new version. The tab disappears once during the restart. To avoid mistaken presses, it starts when pressed twice in a row. It can be used even when "Update automatically" is off.

Both check with the saved channel. If you changed the channel on the screen, save before pressing.
"Update now" runs `update` in a systemd unit separate from the service (`kx-notify-utils-manual-update`).
It cannot be used when the service is not installed as a systemd unit. `kx-notify-utils update` on the command line can be used in that case too.

The status row shows the stage of an update in progress (checking, downloading, test run) or the outcome and time of the last update that ran.
Outcomes left by the timer's automatic updates are shown here too. The record is at `~/.local/state/KxNotifyUtils/update-state.json`.

### When it no longer starts

Unlike updates of the Windows build, there is no mechanism that goes back to the previous version when the replaced version fails to start as the service.
If the new version no longer starts, reinstall a working version by adding `--version` to `get.sh`.

## Settings file

It is at `~/.config/KxNotifyUtils/frame.json`. The first `install` creates it.

```json
{
  "relay": {
    "enabled": true,
    "port": 24207,
    "token": "(created by install)",
    "advertise": true,
    "title_prefix": "PC: "
  },
  "xsoverlay": {
    "websocket_port": 42070
  },
  "update": {
    "auto_update": true,
    "channel": "stable"
  },
  "battery": {
    "enabled": true,
    "low_percent": 20,
    "critical_percent": 10
  },
  "desktop": {
    "enabled": true,
    "serve": true,
    "nested": true
  },
  "service_status": {
    "enabled": false,
    "polling_interval_s": 60,
    "degraded_for_s": 150,
    "major_outage_for_s": 30,
    "recovered_for_s": 90,
    "services": {
      "vrchat": true, "youtube": true, "steam": true,
      "booth": false, "discord": false, "cloudflare": false, "twitch": false
    },
    "feed_url": "https://vrc-status.oxymoron.link/v1/status.json"
  },
  "filter": {
    "mode": "blacklist",
    "apps": []
  },
  "defaults": {
    "timeout_mode": "fixed",
    "timeout": 1.0,
    "dynamic_timeout": {"base": 2.0, "reading_speed": 12.0, "min": 3.0, "max": 15.0},
    "max_body_length": 200,
    "title_template": "{app_name}: {title}",
    "icon": "app",
    "opacity": 0.75,
    "volume": 0.5,
    "sound": "default"
  },
  "rules": [],
  "sleep": {
    "manual_duration_h": 8,
    "schedule": {"enabled": false, "start": "01:00", "end": "08:00"}
  },
  "dashboard": {
    "enabled": true,
    "openvr_library_path": ""
  },
  "log_level": "info",
  "language": "auto"
}
```

- **relay.enabled**: Whether to run the relay from the PC build. It can be `false` if you use the Frame on its own.
- **relay.port**: The port that accepts connections from the PC build. The default is 24207. When you change it, change `frame_relay_port` of the PC build to match. In a setup where the Frame is found over mDNS, the PC build follows automatically. 42071 is used by XSOverlay on the Frame and cannot be specified; if written, it is treated as 24207.
- **relay.token**: The shared token. 16 to 128 characters of alphanumerics, `_` and `-`. When `relay.enabled` is `true`, the service does not start with an empty token.
- **relay.advertise**: Whether to announce over mDNS.
- **relay.title_prefix**: The prefix added to the beginning of the title of notifications from the PC build. The default is `PC: `, which gives titles like "PC: Discord: New message". It is not added to notifications the Frame build issues itself, so you can tell which device a notification is from. Leave it empty to add nothing. Up to 32 characters. Trailing spaces are part of the prefix.
- **xsoverlay.websocket_port**: The port of the WebSocket API of XSOverlay on the Frame.
- **update.auto_update**: Whether to update from the timer.
- **update.channel**: `stable` takes official releases only, and `test` also takes prereleases.
- **battery.enabled**: Whether to notify of the battery level. Even when `false`, the level is shown on the badge in the dashboard.
- **battery.low_percent**, **battery.critical_percent**: The levels (%) at which to notify. 1 to 99, with `critical_percent` smaller than `low_percent`.
- **desktop.enabled**: Whether to relay desktop notifications.
- **desktop.serve**: Whether to stand in when there is no other service that receives notifications (see "Desktop notifications").
- **desktop.nested**: Whether to also read the bus of the desktop that XSOverlay shows inside VR (the nested Plasma). There is no item for it in the dashboard; change it in `frame.json`.
- **service_status**: Service status. The items are the same as `sources.service_status` of the Windows build, and it is disabled by default. A section with only `{"enabled": true}` written by an earlier version is still read as it is, and the other items take their defaults.
- **filter**, **defaults**, **rules**: Narrowing down which notifications are relayed, and how notifications look and sound. The items are the same as in the Windows build. When specifying files for `icon` and `sound`, write paths on the Frame.
- **sleep.schedule**, **sleep.manual_duration_h**: The pause while sleeping. The items are the same as in the Windows build, except that there is no OyasumiVR integration (`sleep.oyasumivr`).
- **dashboard.enabled**: Whether to show the dashboard tab.
- **dashboard.openvr_library_path**: The location of `libopenvr_api.so`. When empty, it is searched for in `/opt/steamvr` and through the OpenVR paths file.
- **log_level**: One of `trace`, `debug`, `info`, `notice`, `warn`, `error`, `fatal`, `none`.
- **language**: One of `auto`, `ja`, `en`. `auto` follows Steam's display language: Japanese when it is Japanese (`japanese`), English otherwise. SteamOS does not change the system locale (`LANG`) when Steam's display language changes, so `~/.steam/registry.vdf` is read before the environment variables. Only when this file is missing, unreadable, or has no language written does it follow the environment variables (`LC_ALL`, `LC_MESSAGES`, `LANG`), using English unless they say Japanese. After changing Steam's display language, restart the service to apply it.

After editing the settings file by hand, apply it with `systemctl --user restart kx-notify-utils.service`.
Items saved from the dashboard are applied without a restart (see "Changing settings from the dashboard").
Saving from the dashboard writes only the items that were changed. Other items edited by hand while the service was running stay in the file, but they affect the behavior only after a restart.
The lists of per-app rules and of the filter are each treated as a single item, not per element. Changing even one rule on the screen replaces the rules in the file with those on the screen.
While a hand-edited settings file cannot be read or does not pass validation, pressing Save in the dashboard writes nothing and changes no behavior. The band at the bottom shows that saving failed, and the draft is kept.
The file contains the token, so it is written with permissions that let only the owner read it (0600).

Logs are kept per day in `~/.local/state/KxNotifyUtils/logs/`.
They can also be read with `journalctl --user -u kx-notify-utils.service`.

## Removing

```
~/.local/bin/kx-notify-utils uninstall
rm ~/.local/bin/kx-notify-utils
rm -r ~/.config/KxNotifyUtils ~/.local/state/KxNotifyUtils
```
