# Setup guide

[日本語](setup.md) | English

These are the steps from installing KxNotifyUtils to receiving Windows notifications inside the HMD during VR.

## 1. Place the executable

Get `KxNotifyUtils.exe` from [Releases](https://github.com/limit7412/KxNotifyUtils/releases) and place it anywhere you like.
There is no installer and no zip to extract.

The location is up to you, but the registration with SteamVR depends on the absolute path of the exe.
If you move it after placing it, it is registered again on the next start (described later).

## 2. Allow access to notifications

Open Windows Settings > Privacy & security > Notifications and allow KxNotifyUtils to access notifications.

The app requests permission on its first start, but there is a known issue where the request keeps being denied for unpackaged Win32 apps.
In that case a tray notification guides you to the settings page, so allow it manually.
Relaying does not start until permission is granted, but the app keeps running in the background and starts relaying as soon as it is granted.

## 3. Start XSOverlay and check connectivity

With XSOverlay running, right-click the tray icon and choose "Send test notification".
If a notification appears inside the HMD, the setup is complete.

If it does not, check the following.

- XSOverlay is build 667 or later (the WebSocket API is available from this build)
- Receiving notifications is not disabled on the XSOverlay side
- In the Sinks tab of the settings window, the WebSocket port matches XSOverlay's setting (42070 by default)

As a fallback when WebSocket does not work, the transport can be switched to UDP.
UDP is a legacy API, however, and is not recommended for permanent use.

### Sending to XSOverlay inside a Steam Frame

Even when XSOverlay runs inside a Steam Frame instead of on the PC, notifications that appear on the PC can be sent to the Frame.
Nothing needs to be installed on the Frame.

With the default setting (destination "Auto"), notifications are sent to the Frame when both of the following hold.

- The app cannot connect to XSOverlay on the PC
- The SteamVR HMD is a Steam Frame

When XSOverlay runs on both the PC and the Frame, notifications go to XSOverlay on the PC.
To show them in XSOverlay on the Frame, set the destination to "XSOverlay on the Steam Frame" in the Sinks tab of the settings window.

If nothing appears on the Frame, check the following.

- The PC can resolve the name `frame.local`. It can if `ping frame.local` gets a reply in the Command Prompt. If not, write the Frame's IP address in "Steam Frame host" in the Sinks tab
- The PC and the Frame are on the same LAN
- With the destination set to "Auto", the log has a line `HMD: ... (Steam Frame: true)`. If it says `false`, the HMD is not being recognized as a Frame, so set the destination to "XSOverlay on the Steam Frame"

The limitations of notifications sent to the Frame are listed in the [configuration reference](configuration.en.md#limitations-when-sending-to-a-steam-frame).

### Relaying through the Frame build

With nothing installed on the Frame, the PC cannot tell whether a notification arrived, and app icons are not shown.
When the Frame build of KxNotifyUtils is installed on the Frame, the PC build sends over WebSocket through the Frame build, and these two limitations go away.

1. Enable Developer Mode in the Frame settings.
2. The first time, open Settings > Developer > Pair new host on the Frame and start pairing.
3. Open "Install on Steam Frame…" from the tray menu of the PC build and press "Install".
4. The first time, approve the pairing confirmation shown in the headset.

The PC build passes and stores the shared token.
If it cannot be installed from the PC, it can be installed by running one line in a terminal on the Frame. See [Frame build](frame.en.md#installing) for details.

The PC build looks for the Frame on the LAN, so there is no need to write an IP address.
While it cannot connect to the Frame build, it sends over UDP as before.
Which one is in use can be seen in the `通知の送り先:` (destination) line of the log.

## 4. Set up SteamVR auto-launch

The first time the app starts while SteamVR is running, it registers itself as a SteamVR application and enables auto-launch.
From then on, starting SteamVR starts KxNotifyUtils too, and quitting SteamVR quits it as well.

Registration can be switched on and off from the tray menu or the SteamVR tab of the settings window.

If you start KxNotifyUtils by hand before SteamVR, OpenVR initialization fails at that point.
Starting KxNotifyUtils does not start SteamVR.
This is for when you only want it running in the background without using VR, or only want to look at the settings.

In this case, initialization is retried every 60 seconds.
If you start SteamVR later, registration and the auto-launch setup are done then, and quitting together works too.

### Checking the state inside VR

Checking "Show a tab in the SteamVR dashboard" in the SteamVR tab of the settings window and saving makes a "KxNotifyUtils" tab appear in the row at the bottom of the SteamVR dashboard. It is not shown by default.
Without taking off the headset, you can check where notifications are being sent right now, whether relaying has stopped, and which notifications were relayed most recently.

Pressing "Settings" at the top right with the laser lets you change the same things as the settings window from inside VR. Text is typed with the SteamVR keyboard, and pressing "Save" applies it. Pausing the relay and sleep mode are in the "Actions" tab (`dashboard` in the [configuration reference](configuration.en.md)).

While the tab is shown, there is the load of drawing the screen and passing it to SteamVR. When you no longer need it, uncheck the same box.

## 5. Adjust how each app looks

Open the settings window with "Settings" in the tray menu.

First, in the "Notification defaults" tab, decide the appearance shared by all notifications.
The display time can be fixed (`fixed`) or variable, calculated from the number of characters (`dynamic`).
The default is a fixed 1 second, with an opacity of 0.75.
Both values give priority to not blocking the view in VR, so lengthen the time if you find you cannot finish reading.

Next, in the "Per-app rules" tab, add the differences for each app.
Rules are evaluated from the top, and the first one whose `match_app_id` is a prefix match is used.
Unchecked items inherit the notification defaults, so check only the items you want to change.

If you do not know what to write in `match_app_id`, choose from "Observed app_id" in the same tab.
It lists the `app_id` of the notifications that arrived since startup, and you can pick one as the condition.

The filter in the same tab narrows down which apps are relayed.
`blacklist` drops the listed apps, and `whitelist` passes only the listed apps.

## 6. Get notified of external service outages

You can receive outages of VRChat or YouTube as notifications inside VR.
This is disabled by default.
To use it, enable "Service status" in the "Sources" tab of the settings window.
Once enabled, a notification appears when the status of VRChat, YouTube or Steam changes.

Which services are reported is switched with the checkboxes in the same place.
Services that are not reported by default, such as Discord and Twitch, can be selected here too.

A notification appears when the status changes and the new status has lasted for a few minutes.
The wait keeps a temporary fetch failure from being reported as an outage, and its length can be changed in the config file (`sources.service_status` in the [configuration reference](configuration.en.md)).
No notification appears for an outage that was already going on at startup, so to see the current status, look at
the status page (<https://vrc-status.oxymoron.link/index.html>).

## 7. Integrate with OyasumiVR

Notifications can be kept from being relayed while [OyasumiVR](https://github.com/Raphiiko/OyasumiVR) is in sleep mode.
Use this when you want to leave the decision of whether you have fallen asleep to OyasumiVR.
In the "Pause while sleeping" tab of the settings window, check "Do not relay while OyasumiVR sleep mode is on" and save.

OyasumiVR 1.11.0 or later must be running on the same PC.
No setting needs to be changed on the OyasumiVR side.
KxNotifyUtils finds the OSCQuery server built into OyasumiVR with mDNS and reads the sleep mode state from it.
The OSCQuery server is enabled by default in OyasumiVR.

Whether the connection was made can be checked with the OyasumiVR state shown in the same group.
If it stays "not found", check the following.

- **Whether OyasumiVR is running**: KxNotifyUtils searches again every 30 seconds, so OyasumiVR can be started later.
- **Whether a firewall is blocking mDNS**: The search uses UDP port 5353. If security software blocks it, OyasumiVR is not found.
- **The OyasumiVR version**: Older versions without the OSCQuery server are not found.

The discovery is recorded in the log. One line is written at `info` when OyasumiVR is found and when it is lost.

OyasumiVR also has a feature that sends notifications to XSOverlay.
The notification of a sleep mode change comes from OyasumiVR, so it can appear even while KxNotifyUtils is holding notifications back.
Turn it off in OyasumiVR's settings if you do not need it.

## Rereading notifications you missed

"Notification history" in the tray menu opens the list of recently relayed notifications.
The list is newest first, and beyond 20 entries the oldest are removed.
Selecting a notification shows its full body in the field below.
A body that was truncated with `max_body_length` in XSOverlay can be read here as it was before truncation.

The "Result" column shows whether the notification could be sent to the sink.
Notifications from a time when XSOverlay was not connected show "Not sent".

The history contains the notifications the app tried to hand to a sink.
Notifications excluded by the filter and notifications discarded by a pause or the pause while sleeping are not included.
Of these, Windows notifications remain in the Windows notification center.

The history is not saved to a file.
Bodies tend to contain personal information and are not recorded in the log either.
The history is lost when KxNotifyUtils quits.

## When it is started twice

Only one KxNotifyUtils process runs per machine.
A second process, for example when SteamVR auto-launch runs after a manual start, finds the existing one and exits without doing anything.
If two processes fetched the same notifications separately, the notifications would arrive in duplicate.

## When notifications do not arrive

**Notifications that do not enter the notification center cannot be fetched.**
While Do Not Disturb (Focus Assist) is on, or when banners are turned off in the app, a notification may not enter the notification center.
The same goes for VR games that suppress notifications through fullscreen optimizations.
Put the apps you want relayed without fail in the priority list of Do Not Disturb.

**Notifications that occur while XSOverlay is not running are discarded.**
Notifications that occur while not connected are discarded, not queued.
When XSOverlay is not running you are most likely outside VR, where the notifications are visible as normal toasts.

**Look at the log.**
"Open log folder" in the tray menu opens `%APPDATA%\KxNotifyUtils\logs\`.
With the log level set to `debug` in the General tab of the settings window, the `app_id` and title of relayed notifications are recorded.
Bodies tend to contain personal information, so they are not recorded even at `debug`.

## When the executable is moved

When the exe is moved, the vrmanifest is recreated and registered with SteamVR again on the next start.
The user does not need to do anything.

However, if it is moved while SteamVR is running, SteamVR recognizes the new path only after the re-registration.
Auto-launch may therefore fail once.
If that bothers you, restart SteamVR.
