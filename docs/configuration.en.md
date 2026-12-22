# Configuration reference

[日本語](configuration.md) | English

The config file is at `%APPDATA%\KxNotifyUtils\config.json`.
It is the same file the settings window reads and writes, so you can edit it in either.
After editing it in an external editor, load it with "Reload config" in the tray menu.

When invalid JSON is read, the app keeps running with the last valid configuration and reports the error with a tray notification.

## Overall structure

```json
{
  "sources": {
    "windows": {
      "enabled": true,
      "polling_interval_ms": 500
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
    "system_health": {
      "enabled": false,
      "polling_interval_s": 1,
      "providers": { "memory": true, "page_fault": true, "nvml": true, "vrcompositor": true },
      "alerts": {
        "memory.physical_usage": {
          "enabled": true, "threshold": 95, "for_s": 120,
          "clear_threshold": 90, "cooldown_s": 600, "notify_clear": false
        },
        "memory.commit_usage": {
          "enabled": true, "threshold": 90, "for_s": 60,
          "clear_threshold": 85, "cooldown_s": 600, "notify_clear": false
        },
        "memory.hard_faults": {
          "enabled": true, "threshold": 2000, "secondary_threshold": 90, "for_s": 60,
          "clear_threshold": 1000, "cooldown_s": 600, "notify_clear": false
        },
        "gpu.thermal_margin": {
          "enabled": true, "threshold": 4, "for_s": 60,
          "clear_threshold": 8, "cooldown_s": 600, "notify_clear": false
        },
        "gpu.cooling_saturated": {
          "enabled": true, "threshold": 6, "secondary_threshold": 95, "for_s": 60,
          "clear_threshold": 10, "cooldown_s": 600, "notify_clear": false
        },
        "gpu.thermal_throttle": {
          "enabled": true, "for_s": 0, "cooldown_s": 600, "notify_clear": false
        },
        "gpu.unresponsive": {
          "enabled": true, "threshold": 5, "for_s": 0,
          "clear_threshold": 1, "cooldown_s": 600, "notify_clear": false
        },
        "steamvr.gpu_wait_failures": {
          "enabled": true, "threshold": 4, "for_s": 0,
          "clear_threshold": 2, "cooldown_s": 600, "notify_clear": false
        }
      }
    }
  },

  "sinks": {
    "xsoverlay": {
      "enabled": true,
      "transport": "websocket",
      "websocket_port": 42070,
      "udp_port": 42069,
      "destination": "auto",
      "host": "localhost",
      "frame_host": "frame.local",
      "frame_relay_port": 24207,
      "frame_token": ""
    }
  },

  "filter": {
    "mode": "blacklist",
    "apps": ["Microsoft.Windows.Explorer"]
  },

  "defaults": {
    "timeout_mode": "fixed",
    "timeout": 1.0,
    "dynamic_timeout": { "base": 2.0, "reading_speed": 12, "min": 3.0, "max": 15.0 },
    "max_body_length": 200,
    "title_template": "{app_name}: {title}",
    "icon": "app",
    "opacity": 0.75,
    "volume": 0.5,
    "sound": "default"
  },

  "rules": [
    {
      "match_app_id": "com.squirrel.Discord",
      "volume": 0.8,
      "sound": "C:/sounds/discord.wav"
    }
  ],

  "steamvr": {
    "auto_launch_registered": true,
    "last_exe_path": "D:/tools/KxNotifyUtils.exe",
    "auto_launch_configured": true
  },

  "dashboard": {
    "tab_enabled": false
  },

  "update": {
    "check_enabled": true,
    "channel": "stable",
    "notified_version": ""
  },

  "sleep": {
    "manual_duration_h": 8,
    "schedule": { "enabled": false, "start": "01:00", "end": "08:00" },
    "oyasumivr": { "enabled": false, "poll_interval_s": 5 }
  },

  "log_level": "info",
  "language": "auto"
}
```

`sources` and `sinks` are objects keyed by identifier.
When sources or sinks are added in the future, new keys are simply added, and the existing keys can be read as they are.

## sources.windows

Watches Windows desktop notifications.

- **enabled**: Whether to use this source.
- **polling_interval_ms**: The interval at which the notification list is checked. Specify 100 to 5000. The default is 500.

A shorter interval reduces the delay before a notification appears, but uses more CPU.
At 500 milliseconds there is almost no perceptible delay.

## sources.service_status

Detects outages of external services and turns them into notifications ([#5](https://github.com/limit7412/KxNotifyUtils/issues/5)).
It is a source for telling, during VR play, whether a problem is an outage on the VRChat side or a problem in your own environment.
This feature is a beta, and its behavior may change in future updates.

- **enabled**: Whether to use this source. The default is false.
- **polling_interval_s**: The interval at which the feed is checked. Specify 30 to 3600. The default is 60.
- **degraded_for_s**: Report a partial outage when a non-normal state has lasted this many seconds. Specify 0 to 3600. The default is 150.
- **major_outage_for_s**: Report when a major outage has lasted this many seconds. Specify 0 to 3600. The default is 30.
- **recovered_for_s**: Report a recovery when the normal state has lasted this many seconds. Specify 0 to 3600. The default is 90.
- **services**: Keyed by service id, whether to report that service. Ids that are not written are not reported. The three reported by default are `vrchat`, `youtube` and `steam`.
- **feed_url**: The URL of the feed. The default is the prod feed of the status server (`status-server/`).

The data comes from the feed JSON of the status server, not from each service's status page.
The status server looks at each service every minute and distributes them already classified into four levels: normal, partial outage, major outage and unknown.
The services in the feed are `vrchat`, `youtube`, `steam`, `booth`, `discord`, `cloudflare` and `twitch`.

A notification appears when the level of a service changes and the new state has lasted.
Partial and major outages use the warning and error icons respectively, and a recovery uses the default icon.
The title looks like "VRChat: Partial outage", and the body contains the one line the feed attached (an incident name, for example).

The change is not reported at once so that temporary fetch failures that are not outages are not reported.
The status server fetches YouTube, Steam and BOOTH by itself to classify them, lowers a service to partial outage if even one fetch fails, and does not raise it back for three feeds (about 2 minutes).
When changes were reported immediately, every single timeout produced two notifications, an outage and a recovery.

How long a state has lasted is measured with the generation time of the feed.
The feed is generated about every 60 seconds, so the defaults correspond to the following counts.

| Item | Default | When it is reported |
| --- | --- | --- |
| `degraded_for_s` | 150 | When 4 non-normal feeds in a row have been seen |
| `major_outage_for_s` | 30 | When 2 major outage feeds in a row have been seen |
| `recovered_for_s` | 90 | When 3 normal feeds in a row have been seen |

The defaults are not multiples of 60 because the generation time varies by a few seconds while waiting for responses from the origins.
With a multiple, the feed at which it is reported would shift by one depending on that variation, even for the same number of feeds in a row.
With 0, the change is reported at the feed where the level changed.

What `degraded_for_s` measures is not the length of a partial outage but the length of the non-normal state.
Even when the level moves back and forth between partial and major outage, the unusable state continues.
If the non-normal state continues without a major outage reaching `major_outage_for_s`, it is reported as a partial outage.

Reports are made when the level becomes worse than the one already reported, and when it returns to normal.
If a major outage follows after a partial outage was reported, it is reported again.
Easing from a major outage to a partial outage is not reported, and a later return to a major outage is not repeated either.
A recovery is reported only when an outage has been reported.

These three items do not appear in the settings window. Write them in the config file to change them.
Saving from the settings window keeps the written values as they are.

An outage in progress at startup is not reported.
The app is started by SteamVR auto-launch, so reporting it would show the same outage every time you start VR.
An outage in progress is recorded in the log.
It is treated as already reported, so a change to a worse level and the recovery are reported.

Changes to unknown and returns from unknown are not reported either.
Unknown means the origin could not see that service, which is not an outage of the service.
If the level changed across an unknown period, it is reported once it can be classified again and the new state has lasted.
The length is not measured again during the unknown period.

When the feed cannot be fetched, this is only written to the log as a warning and no notification appears.
Being told on every start in an environment without a network connection would give you nothing to act on.

Making `polling_interval_s` shorter than 60 does not let you notice changes sooner.
The feed itself is updated every minute.

`feed_url` is an item for pointing at a local server or the feed of the dev environment to check behavior, and is not something to touch in normal use.
It therefore does not appear in the settings window of stable releases. Saving from the settings window keeps the written value as it is.

In prereleases (`X.Y.Z-testN`) and locally built exes, "Feed" appears in the Sources tab of the settings window, with the following three choices.

| Choice | `feed_url` |
| --- | --- |
| prod | `https://vrc-status.oxymoron.link/v1/status.json` (default) |
| dev | `https://vrc-status-dev.oxymoron.link/v1/status.json` |
| custom | The URL written in the config file, unchanged |

The default is prod in prereleases too. The dev feed is read only when you choose dev and save.
The dev feed is for checking changes to the status server before they go to prod, and it may be stopped or contain test data.

If you update to a stable release with the feed still pointing at dev or a local server, "Feed" appears in the stable release too.
This is so that you can go back to prod from the screen; after switching back to prod, saving and reopening the settings window, it no longer appears.

How the notifications look is decided by `defaults` and `rules`, as with the other sources.
The `app_id` has the service id appended, like `service_status.vrchat`, so
writing `service_status` in `match_app_id` applies a rule to all services, and `service_status.vrchat` to VRChat only.

## sources.system_health

Watches measurements of the PC and turns signs of trouble into notifications.
It is a source for letting you act, by closing apps, lowering the load or restarting, before the PC gets into trouble during VR.
This feature is a beta, and its behavior may change in future updates.

It is disabled by default.
Set `enabled` to true to use it.
The bundled thresholds are initial values decided from the records of a single PC, and it has not been checked whether they produce too many notifications in other environments.

The unit of monitoring is a rule.
A rule defines which measurement, on which side of a threshold, for how many seconds, triggers an alert, and the definitions are bundled with the app.
What the configuration can change is, per rule, whether it is enabled and numbers such as the threshold and the duration.

- **enabled**: Whether to use this source. The default is false.
- **polling_interval_s**: The interval at which the measurements are checked. Specify 1 to 60. The default is 1.
- **providers**: Keyed by the id of a measurement provider, whether to use that provider. Providers that are not written are used.
- **alerts**: Keyed by rule id, the settings of that rule. Rules that are not written are enabled with their defaults.

One entry of `alerts` can have the following items.
Every item can be omitted, and an omitted item takes the rule's default.

- **enabled**: Whether to use this rule.
- **threshold**: The threshold for alerting.
- **for_s**: How many seconds the condition must last before alerting. Specify 0 to 3600. 0 is immediate.
- **clear_threshold**: The threshold for clearing. When omitted, it is the value a rule-specific margin away from `threshold`.
- **secondary_threshold**: The threshold of the second condition. Only rules that combine two measurements use it.
- **cooldown_s**: The number of seconds after an alert before the same rule can alert again. Specify 0 to 86400.
- **notify_clear**: Whether to notify when the alert clears. The default is false.

### Bundled rules

| id | Provider | Condition | Duration | Clears | Re-alert interval | Icon |
|---|---|---|---|---|---|---|
| `memory.physical_usage` | `memory` | Physical memory usage is 95% or more | 120 s | 90% or less | 600 s | warning |
| `memory.commit_usage` | `memory` | Committed memory is 90% or more of the limit | 60 s | 85% or less | 600 s | warning |
| `memory.hard_faults` | `page_fault`, `memory` | Page reads from disk are 2000 or more per second, and physical memory usage is 90% or more | 60 s | Reads are 1000 or fewer per second, or usage is 85% or less | 600 s | warning |
| `gpu.thermal_margin` | `nvml` | The margin to the GPU's operating limit is 4°C or less | 60 s | The margin is 8°C or more | 600 s | warning |
| `gpu.cooling_saturated` | `nvml` | The margin is 6°C or less, and the fan is at 95% or more | 60 s | The margin is 10°C or more, or the fan is at 85% or less | 600 s | warning |
| `gpu.thermal_throttle` | `nvml` | The GPU's thermal limit is active | Immediate | It stops being active | 600 s | error |
| `gpu.unresponsive` | `nvml` | Fetching the GPU measurements is delayed by 5 seconds or more | Immediate | The delay is 1 second or less | 600 s | error |
| `steamvr.gpu_wait_failures` | `vrcompositor` | SteamVR's failures to wait for GPU work number 4 or more in the last 60 minutes | Immediate | 2 or fewer | 600 s | warning |

The numbers are initial values decided from the investigation records of a single PC.
`memory.physical_usage` is based on a record of 32 GB of physical memory being full on a PC that had been in VR for a long time.
If notifications are too many or too late, adjust `threshold` and `for_s`.

### Memory rules

`memory.commit_usage` and `memory.hard_faults` are based on the records of a day when SteamVR crashed.
That day, committed memory had grown to 51 GB.

- **memory.commit_usage**: Judged by the ratio of committed memory to the commit limit. The commit limit is the sum of physical memory and the page file, and when it is reached, memory allocation by apps fails. It is watched separately from physical memory usage because memory that is only allocated and not used does not consume physical memory and does not show in the usage. The limit differs per PC with the page file setting, so the threshold is a ratio, not an absolute amount.
- **memory.hard_faults**: Judged by the per-second number of pages read from disk (hard page faults). `threshold` is the count per second, and `secondary_threshold` is the physical memory usage (%). Reads also increase when apps start or files are loaded, so high physical memory usage is added as a condition, and only paging caused by a lack of memory is reported. The count is the average of the last 10 seconds.

The count threshold of `memory.hard_faults` was not decided by measuring values when memory was short.
Page reads reach 700 per second just from reading files that are not in the cache.
On a PC where physical memory usage is always above 90%, the second condition always holds, so 2000 per second is the value raised far enough that loading a world does not trigger an alert.
The count at which sustained paging makes things sluggish depends on the speed of the storage device, so look at the normal value under "Current state" in the settings window and adjust.
The count is derived from the same counter as "Memory\Page Reads/sec" in Performance Monitor.

### GPU temperature rules

The three GPU temperature rules are an experimental implementation.
They are based on the investigation of a failure in which the GPU stops responding during VR and video output is lost, and aim to create a chance to lower the load before it stops.
On the investigated PC, the stops occurred at 84°C or more against an operating limit of 88°C, with the fan at 100%.
However, the same temperature also lasted for more than an hour on days without a stop, so a notification does not necessarily mean a stop is near.

The measurements come from NVML, which the NVIDIA driver provides.
On a PC without an NVIDIA GPU, the provider `nvml` is unavailable, and these three rules and `gpu.unresponsive` do not alert.
That it was unavailable is only written to the log at info, with no notification and no error.

Temperature is judged not by its absolute value but by the margin to the operating limit that the driver returns.
The limit differs per model, and an absolute threshold would not fit other models.
On models that do not return an operating limit, the margin to the temperature at which slowdown begins is used instead.
On models that return neither, the margin cannot be calculated, and `gpu.thermal_margin` and `gpu.cooling_saturated` do not alert.
When fetching begins, the temperatures the driver returned and the limit used to calculate the margin are written to the log.

- **gpu.thermal_margin**: `threshold` is the margin to the limit (°C). A smaller value is worse, so specify `clear_threshold` as `threshold` or more.
- **gpu.cooling_saturated**: Reports the state where the fan command is close to full but the temperature has no margin. `threshold` is the margin (°C), and `secondary_threshold` is the fan value (%). The fan value is the command the driver is issuing, not a measured speed. A fault where the fan does not spin as commanded cannot be told apart.
- **gpu.thermal_throttle**: Reports that the driver reduced performance to lower the temperature. The measurement is binary, active or not, so `threshold` and `clear_threshold` are not changed.

On a PC with several GPUs, the value of the one with the smallest margin is used.
The thermal limit is considered active if it is active on any one of them.

When the GPU stops responding, fetching from NVML stops returning as well.
Fetching is done on a thread separate from the main loop, so the tray and the relaying of notifications do not stop in the meantime.
When the values have not been updated for 5 seconds (or three times `polling_interval_s`, if that is longer), judging with the old values stops and a warning is written to the log.
The temperature and fan rules are treated as having no value available.

`gpu.unresponsive` reports that updates have stopped.
Its measurement is the number of seconds by which fetching is behind the scheduled interval (`polling_interval_s`).
On the day SteamVR crashed, fetching stopped for up to 22 seconds before the crash.
If the GPU stays stopped, the notification does not appear in the HMD. This rule gives a chance to act only when the response comes back after stopping.

### SteamVR log rule

`steamvr.gpu_wait_failures` reads the log of the SteamVR compositor (`vrcompositor.txt`).
When GPU work does not finish in time, the compositor leaves "Failed to wait for GPU work" in the log.
On the day SteamVR crashed, this line appeared 8 times in the 2 hours before the crash.

The measurement is the number of times this line was appended in the last 60 minutes.
However, lines that follow the previous line within 60 seconds are counted together as one.
Failures come in bursts of a few to a few dozen lines within several seconds, and counting lines would exceed the threshold with a single hitch.
The few dozen lines that appear when SteamVR is closed also count as one.
The 60-minute window is fixed and cannot be changed in the configuration. What can be changed is the count threshold.

This line also appears on days without a crash.
Counting a day and a half of logs, there were 5 in the 66 minutes before a crash, while there were up to 6 in 60 minutes in periods without a crash.
The count alone cannot distinguish the time before a crash, so read this notification as a notice that delays in GPU work are happening repeatedly.
Once the failures stop, those older than 60 minutes drop out of the count, and the alert clears when the count falls to `clear_threshold`.

Only lines appended after the source started are counted.
Counting lines from before the start would bring the notification back on every start because of earlier failures.
SteamVR recreates the log on every start. A recreated log is read from the beginning.

The location of the log is obtained from `log` in `%LOCALAPPDATA%\openvr\openvrpaths.vrpath`.
If that fails, `%ProgramFiles(x86)%\Steam\logs` is tried.
On a PC with no log in either place, this rule is treated as having no value available and does not alert.

### Alerting and clearing

A notification appears only once, when the condition has lasted for `for_s`.
The same notification is not repeated while the condition continues.
If the condition stops holding while the duration is being counted, the count starts over.

A rule that has alerted stays alerting until the measurement reaches `clear_threshold`.
A value looser than `threshold` is used for clearing so that alerting and clearing are not repeated every time the value moves up and down around the threshold.
For that reason, specify `clear_threshold` as `threshold` or less for rules where a larger value is worse, such as usage.

Even if the condition holds again after clearing, the rule does not alert until `cooldown_s` has passed since the previous alert.
If `cooldown_s` passes while the condition continues, it alerts at that point.

Clearing is not notified by default.
A rule with `notify_clear` set to true notifies the clearing with the default icon.
Both alerting and clearing are written to the log.

### Rules that are not written

When the source is enabled, rules not written in `alerts` are enabled with their defaults.
`sources.service_status.services` treats ids that are not written as disabled, but here it is the opposite.
This is so that enabling the source alone runs all the bundled rules, without adding each rule.
For a rule you want to stop, write `"enabled": false` explicitly.

Writing an id that is not bundled in `alerts` or `providers` is not an error.
That it was skipped is written to the log as a warning.
This lets an earlier version read a configuration written by a version that added rules.

### Relation to other settings

While paused and while sleeping, notifications are discarded, as with the other sources.
A rule that alerts during that time stays alerting, and no notification appears until it clears.

`sources.system_health` can be edited in the settings window.
The enable checkbox is in both the "Sources" tab and the "System health" tab, and changing one changes the other.
"Alert on this condition" is checked by default for every rule, so enabling the source runs all the bundled rules.
The frame in the Sources tab shows whether monitoring is on and the numbers of rules that are alerting and rules whose condition is met.
The numbers of the rules are in the "System health" tab, which can be opened with "Open system health settings" in the Sources tab.
The page for each rule lists whether it is enabled, the threshold, the clear threshold, the duration in seconds and the interval before re-alerting.
Leaving the clear threshold field empty writes no `clear_threshold` and uses the value derived from the threshold.
The top of the tab shows the current measurements. The operating limit of a GPU differs per model, so decide the margin thresholds by looking at these values.
The measurements appear after the source is enabled and saved.

"Current state" at the top of the rule pages lists the state and measurement of every rule.
The display is updated every 2 seconds. The state is one of the following.

| State | Meaning |
|---|---|
| Not monitoring | The source is disabled |
| Disabled | That rule is disabled |
| Value unavailable | The measurement needed for the judgment is not available. GPU rules are in this state with non-NVIDIA GPUs, and the SteamVR rule on a PC without the SteamVR log |
| Normal | The condition does not hold |
| Condition met | The condition holds, and the duration or the interval before re-alerting is being counted. The remaining seconds until the notification are shown |
| Alerting | A notification has been issued and the measurement has not returned to the clear value |

The measurement row shows the alert and clear thresholds in addition to the current value.
What is shown is the state under the saved configuration, and values being edited are not reflected until saved.

`providers` does not appear in the settings window. Edit the config file and load it with "Reload config" in the tray menu.
Saving from the settings window keeps the values of items that are not on the screen.

How the notifications look is decided by `defaults` and `rules`, as with the other sources.
The `app_id` has the rule id appended, like `system_health.memory.physical_usage`, so
writing `system_health` in `match_app_id` applies a rule to all rules, and `system_health.memory` to the memory rules only.

## sinks.xsoverlay

Sends notifications to XSOverlay.

- **enabled**: Whether to use this sink.
- **transport**: `websocket` or `udp`. The default is `websocket`.
- **websocket_port**: The port of XSOverlay's WebSocket API. The default is 42070.
- **udp_port**: The port of the legacy UDP API. The default is 42069. This port is also used when sending to a Steam Frame.
- **destination**: How the destination is chosen. One of `auto`, `pc`, `frame`. The default is `auto`.
- **host**: The host of XSOverlay on the PC. The default is `localhost`.
- **frame_host**: The host name or IP address of the Steam Frame. The default is `frame.local`.
- **frame_relay_port**: The port of the Frame build's relay. The default is 24207. It is used only when the Frame build could not be found on the LAN. The default of earlier versions, 42071, is a port used by XSOverlay on the Frame, so it is treated as 24207 even if it remains in the config file.
- **frame_token**: The token shared with the Frame build. The default is empty, and the relay is not used while it is empty.

`udp` is kept as a fallback for when WebSocket has problems, and is not recommended for permanent use.

### How the destination is chosen

XSOverlay runs both on the PC and inside a Steam Frame.
Each notification is sent to only one of them. Sending to both would show the same notification twice when XSOverlay runs on both.

- **auto**: Sends to the PC if a WebSocket connection to XSOverlay on the PC is established. Sends to the Frame only when it is not connected and the SteamVR HMD is a Steam Frame.
- **pc**: Always sends to XSOverlay on the PC.
- **frame**: Always sends to XSOverlay on the Steam Frame.

`auto` does not change the behavior for users who do not use a Frame.
While XSOverlay on the PC is in use, notifications go to the PC even when the HMD is a Frame, because what XSOverlay on the PC displays reaches the Frame together with the game image.

When `transport` is `udp`, there is no way to know whether XSOverlay on the PC can be reached.
In that case `auto` decides on the HMD alone: to the Frame if it is a Steam Frame, to the PC otherwise.

Whether the HMD is a Steam Frame is decided from the HMD name read from SteamVR.
While SteamVR is not running this cannot be decided, and `auto` sends to the PC.
The name used for the decision is written to the log in a `HMD: ...` line whenever it changes.

### Two routes to a Steam Frame

XSOverlay on the Frame accepts WebSocket only from the Frame itself, and only UDP reaches it directly from the PC.
There are therefore two routes to the Frame.

- **Relay**: Send over WebSocket to the [Frame build](frame.en.md) installed on the Frame, which passes it to XSOverlay.
- **UDP**: Send directly to XSOverlay on the Frame over UDP. Nothing is needed on the Frame.

The relay is used while `frame_token` is set and the Frame build is connected.
Otherwise UDP is used. A notification that failed to be sent through the relay is also resent over UDP on the spot.
Which one is in use is written to the log every time it switches, like `通知の送り先: Steam Frame（中継）` (destination: Steam Frame (relay)).

`transport` and `websocket_port` are used only for XSOverlay on the PC. The route to the Frame is decided by the rules above regardless of the value of `transport`.

The Frame build is located with mDNS. The service the Frame build announces on the LAN (`_kxnotifyutils._tcp.local`) is queried, and the app connects to the IP address and port of whoever answers.
When it is not found, or the connection to the one found fails, the app connects to `frame_host` and `frame_relay_port`.
While `frame_token` is empty, it neither searches nor connects.

`frame_token` is the value displayed by `kx-notify-utils token` of the Frame build, 16 to 128 characters of alphanumerics, `_` and `-`.
It is stored in plain text in the config file.

### Limitations when sending to a Steam Frame

While sending over UDP, the following limitations apply. While sending through the relay, the first and second go away.

- The PC can tell neither whether the notification arrived nor whether XSOverlay on the Frame is running. The notification history shows "Sent".
- App icons are replaced by the default icon. With an image the notification does not fit in one packet, and losing just one of the fragments loses the whole notification. Built-in icons such as `warning` are shown as they are.
- XSOverlay treats this UDP API as legacy. A future version may stop accepting it.

The default of `frame_host`, `frame.local`, is the name the Frame announces on the LAN.
If you changed the Frame's host name, write that name with `.local` appended. Where the name cannot be resolved you can write an IP address, but the IP address can change with the router's assignment.
The name is resolved again every 60 seconds. When it cannot be resolved, it is not retried for 30 seconds, and notifications in the meantime are discarded.

A configuration with no enabled sink cannot be saved.
Running in the background with nowhere to relay to most likely means the configuration was written incorrectly.

## filter

Decides which apps' notifications are relayed.

- **mode**: `blacklist` (drops the listed apps) or `whitelist` (passes only the listed apps).
- **apps**: An array of strings compared with `app_id` by prefix match.

`app_id` is the identifier Windows gives to an app (AppUserModelId).
What to write can be chosen from "Observed app_id" in the Per-app rules tab of the settings window.

## defaults and rules

`defaults` is the appearance shared by all notifications, and `rules` holds the differences per app.
Each entry of `rules` only needs the differences from `defaults`; items that are not written inherit `defaults`.

`rules` is evaluated from the top, and the first entry whose `match_app_id` is a prefix match is used.
The order matters, so put narrow conditions first and broad conditions later.

The following items can be specified.

- **timeout_mode**: With `fixed`, the seconds of `timeout` are used as they are; with `dynamic`, the time is calculated from the number of characters. The default is `fixed`.
- **timeout**: The display time (seconds) for `fixed`. The default is 1.0. Since the notification overlaps the view in VR, being short enough not to block the view takes priority over the time needed to read it. Switch to `dynamic` if you want to read long notifications to the end.
- **dynamic_timeout**: The coefficients for `dynamic`. The display time is `base + characters / reading_speed` clamped by `min` and `max`. The number of characters is the total of the title and the body. Specify `min` and `max` as values greater than 0. In `rules` each coefficient can be written separately, and coefficients that are not written inherit `defaults` (for example `"dynamic_timeout": { "base": 5.0 }`).
- **max_body_length**: The maximum number of characters of the body. Specify 0 to 5000. The excess is truncated and an ellipsis is added at the end. With 0 the body is not included. There is no value meaning unlimited.
- **title_template**: How the title is built. `{app_name}`, `{app_id}`, `{title}` and `{body}` are expanded.
- **icon**: `app` (uses the app's icon and falls back to `default` if it cannot be obtained), `default`, `warning`, `error`, or the path of a PNG file. When a path is specified, the content is checked on saving, and it cannot be saved unless it is a PNG. If the file is replaced after saving and is no longer a PNG, it falls back to `default`.
- **opacity**: The opacity. Specify 0.0 to 1.0, where 1.0 is opaque. The default is 0.75, which is slightly see-through. When opaque, the view in that area is completely blocked while the notification is shown.
- **volume**: The volume of the notification sound. Specify 0.0 to 1.0.
- **sound**: `default`, `warning`, `error`, the path of an audio file, or an empty string (mute).

`dynamic_timeout` of `defaults` is chosen from presets in the "Notification defaults" tab of the settings window (issue #45).
There are five levels from Shortest to Longest, and Custom, where you set the coefficients yourself.
Choosing a level fills in the four coefficients together, and the coefficient fields can no longer be edited.
Going back to Custom enables the fields, and each coefficient can be edited as before.

Shortest starts from the point where a test notification takes 1 second, the same as the `fixed` default.
You can raise the level from there while comparing with the current appearance using "Send test notification".

Each level fills in the following coefficients.

- **Shortest**: `base` 0.0, `reading_speed` 100.0, `min` 1.0, `max` 3.0
- **Shorter**: `base` 1.0, `reading_speed` 40.0, `min` 2.0, `max` 8.0
- **Standard**: `base` 2.0, `reading_speed` 12.0, `min` 3.0, `max` 15.0
- **Longer**: `base` 3.0, `reading_speed` 9.0, `min` 5.0, `max` 20.0
- **Longest**: `base` 4.0, `reading_speed` 6.0, `min` 8.0, `max` 30.0

`reading_speed` of Shortest is not a reading speed but the number of characters it takes to add 1 second.
This level gives priority to not blocking the view, so the value is larger than the speed at which the text can actually be read.

What is written to the config file is the actual coefficient values, not the name of the level.
Writing the name would create two paths, by name and by value, for resolving the per-coefficient overrides in `rules`.
If hand-written coefficients match no level, they are shown as Custom when the window is opened.
The override rows in the Per-app rules tab are outside the presets and are still edited per coefficient.

`opacity` and `volume` of `defaults` are edited with sliders in the "Notification defaults" tab of the settings window (issue #36).
The step is 0.01, and **even if you wrote a fine value such as `0.755` by hand, saving from this screen rounds it to `0.76`.**
Just opening the window does not rewrite it, but the rounding difference counts as an edit, so the unsaved-changes warning appears if you try to close as it is.
To keep a fine value, edit the config file directly and do not save from this screen.

The overrides on the `rules` side are input fields and are not subject to this rounding.

The only match condition of `rules` at present is `match_app_id`.
Names beginning with `match_` are reserved for conditions, so that per-source rules can be written when sources are added.

## steamvr

- **auto_launch_registered**: Whether the app is registered for SteamVR auto-launch.
- **last_exe_path**: The path of the executable at the last registration. Used to detect a move.
- **auto_launch_configured**: Whether the auto-launch registration has been settled at least once. Used to decide whether to do the first automatic registration. It is set when the app registers and when the user unregisters.

All of them are records the app writes, not items to edit by hand.

## dashboard

- **tab_enabled**: Whether to show a tab in the SteamVR dashboard. The default is `false`. In the settings window it is in the SteamVR tab.

It is not shown by default because, while the tab is shown, the screen keeps being drawn and passed to SteamVR, which costs that much load. While it is `false`, no tab is created and no screen is drawn.
Turning `tab_enabled` off and saving in the settings page inside the tab removes the tab on the spot. Use the settings window to show it again.

In the 0.2.6 test versions, this item was named `enabled` and its default was `true`. The `enabled` written by a test version is not read, so the tab also stops appearing after upgrading from a test version. To keep using it, turn it on again in the settings window.

The tab shows the following four things.

- The destination of notifications (XSOverlay on the PC or the Steam Frame, and whether it is connected)
- Whether relaying is on, and if it is stopped, the reason (pause, pause while sleeping)
- The system health measurements (memory usage and GPU temperature). While `sources.system_health` is disabled, it reads "Not monitoring"
- The time, app name and title of the 6 most recently relayed notifications. For notifications the sink did not accept, the app name is red

The list shows up to the title. Pressing a row with the laser moves to the page for that notification, which shows the time, the app name, the title and the whole body with wrapping. "Back" returns to the list.
A body that does not fit on one screen is paged with `<` and `>` at the bottom left. The body is the one before truncation by the per-app rules.
Even if a new notification arrives while the page is open and that notification scrolls out of the list, the page keeps showing the notification it was opened with.
Read notifications older than the 6 shown with "Notification history" in the tray menu.

Pressing "Settings" at the top right with the laser moves to the settings page. "Back" returns to the previous page.
The settings page lays out the same content as the settings window in the same order. The tabs are, in order, "General", "Pause while sleeping", "Sources", "System health", "Sinks", "Notification defaults", "Per-app rules", "SteamVR" and "About", and the frames and items inside the tabs are in the same order as the settings window. Every item that can be changed in the settings window can be changed here too.

The flow of saving is the same as the settings window as well. A pressed value or typed text only goes into a draft and does not change the behavior. Pressing "Save" at the bottom right validates the draft, writes it to the config file and applies it. While there are unsaved changes, the "Save" button is colored.
When validation fails (a malformed time, no enabled sink left, and so on), nothing is written and the band at the bottom shows the reason. The band is one line, so when there are several reasons it shows the first one and the number of the rest.
Pressing "Back" with unsaved changes only warns the first time and does not go back. Pressing it once more discards the changes and goes back. This is the same handling as "Close" in the settings window.
"Send test notification" does not save and sends with the notification defaults being edited.

Rows are operated as follows.

| Control in the settings window | Row in the dashboard | Operation |
| --- | --- | --- |
| Checkbox | On/off display | Toggles each time the row is pressed |
| Dropdown, radio buttons | Choice | `<` and `>` move to the previous and next choice |
| Spin box, slider | Number | Moved with `−` and `+`. Pressing the value lets you type it with the keyboard |
| Input field | Text field | Pressing it brings up the SteamVR keyboard. Pressing Done puts the text in the field |
| Button | Button | Takes effect on the spot when pressed |

The step of one press of `−` or `+` is 100 milliseconds for the polling interval, 30 seconds for the check interval of service status, 10 for the maximum body length and for the system health re-alert interval, 0.05 for opacity and volume, and 1 for the others. To move far or to set a fine value, press the value and type it.
When characters that cannot be read as a number are typed into a number field, they are not put in the field and the band at the bottom tells you.
If the keyboard is closed without pressing Done, the field is not changed.

A tab that does not fit on one screen is paged with `<` and `>` at the left of the band at the bottom.

There are three places where the controls differ in form from the settings window, because the screen can only hold a single column of rows.

- **Per-app rules**: The list of rules is the "Rule to edit" row. Choose a rule with `<` and `>`; the value shows its position, its condition and the number of overridden items. "Add", "Remove", "Up" and "Down" act on the selected rule. In an override row, the left is the on/off of whether to override and the right is the value field. Turning it on starts from the current value of the notification defaults.
- **System health**: The page for each rule is chosen with the "Rule to show" row. Choosing "Current state" shows the state and measurement of every rule.
- **About**: The third-party license notices are read by paging.

There is one tab at the end that the settings window does not have. It is the "Actions" tab, with on/off switches corresponding to "Pause relay" and "Sleep mode" in the tray menu, because the tray cannot be pressed from inside VR. These two take effect when pressed, without waiting for a save. They are not written to the config file.

Buttons also take effect without waiting for a save. "Open Windows notification settings", "Open repository", "Open the release page" and "Install on Steam Frame…" open a screen on the PC desktop. It does not appear inside VR, so operate it with some means of seeing the desktop (the SteamVR desktop view, for example).
"Apply and restart" does not work while there are unsaved changes. Save first, or discard the changes.

As with saving from the settings window, saving writes every item on the screen. Content edited by hand in the config file for which "Reload config" has not been chosen yet is overwritten by saving.
When the configuration changes elsewhere (the settings window, reloading the config file, installing the Frame build) and nothing is being edited in the dashboard, the changed content is shown as it is. If an edit is in progress, the draft is not discarded and the band at the bottom tells you that the configuration was changed. The settings window handles this the same way.
While an update is being applied, the config file has been handed over to the new version, so nothing is saved.

Unchecking "Show a tab in the SteamVR dashboard" and saving removes the tab itself. To bring it back, turn it on again in the settings window.

While sending over UDP, there is no way to check whether the notification reached the destination.
The mark on the destination badge therefore turns neither green nor red.

The tab is shown only while SteamVR is running.
If KxNotifyUtils was started before SteamVR, the tab appears within 30 seconds after the SteamVR integration connects.
When the tab could not be created or drawn, only the tab is not shown and relaying continues. The reason is written to the log.

## update

Settings for the update check ([#10](https://github.com/limit7412/KxNotifyUtils/issues/10)).

- **check_enabled**: Whether to look at GitHub Releases at startup and every 24 hours. The default is `true`.
- **channel**: Specify `stable` or `test`. The default is `stable`.
- **notified_version**: The tag of the version already announced with a balloon. It is a record the app writes, not an item to edit by hand.

The distribution is a single exe file with no installer.
There are no update notices through an installer, so without checking you would not notice a new version until you went to look at the release page.

`stable` looks at stable releases (`X.Y.Z`) only.
`test` also looks at the prereleases (`X.Y.Z-testN`) generated automatically on merges into master.
For the same `X.Y.Z`, the stable release is treated as newer.

When a new version is found, it is announced once with a tray balloon.
The announced version is kept in `notified_version`, so the same version is not announced again after a restart.
The app is started by SteamVR auto-launch, so without remembering it the same balloon would appear every time you start VR.
The About tab of the settings window shows the version found and a button to open the release page.
To check right away, press "Check for updates". It is in the tray menu, in the About tab of the settings window, and in the About tab of the settings in the SteamVR dashboard. It is the same check wherever it is pressed, and the result appears in the About tab and in a balloon.

When there are so many releases that the list could not be fetched completely, the app does not say "up to date".
A newer version may remain in the range that could not be fetched.
Pressing from the tray menu in that case shows "Could not confirm the latest version".

When a check fails, an automatic check only writes a warning to the log and does not tell you.
Being told on every start in an environment without a network would give you nothing to act on.
Only when pressed from the tray menu does the app tell you that it could not check.

Even with `check_enabled` set to `false`, the manual check from the tray menu can be used.
A version found manually is shown in the About tab even when checking is disabled.

When `check_enabled` is `true`, changing `channel` triggers a new check on the spot.
The previous result belongs to another channel and cannot be left on display until the next check.

When it is `false`, no new check is made.
Turning automatic checks off is an instruction not to go and look,
and changing the channel selection is not in itself a request to check.
Use "Check for updates" when you want to check on the new channel.
Until then, the About tab shows "Update checking is disabled" instead of a result from another channel.

A locally built version (`0.1.0-dev`) does not check.
It falls outside the tag format in use, and its order relative to release versions cannot be determined.

## Downloading and replacing on update

After a new version is found, the app can go as far as swapping the executable.

A download starts only when the user presses for it.
Use "Download the update" in the tray menu or in the About tab.
This avoids silently transferring several MB; nothing is fetched automatically.

The download is verified against the sha256 calculated by GitHub.
If verification fails, the partial file is discarded. A file cannot be placed as the executable
without confirming that what was fetched belongs to that release.
If the release has no executable attached or no digest, nothing is fetched.
In that case, download by hand from the release page.

**By default, the replacement happens at the next start.**
Swapping in the middle of a VR session would interrupt the relaying of notifications in the meantime.
A balloon appears when the download finishes, and after that you need to do nothing.
The next time the app starts, the executable is swapped before the app settles into the background.

If you are in a hurry, press "Apply the update and restart" in the tray menu or "Apply and restart" in the About tab.
The swap happens on the spot and the new version starts.

The replacement proceeds as follows.
It uses the property of Windows that a running exe cannot be overwritten but can be renamed.

1. Move the running executable aside to `KxNotifyUtils.exe.old`
2. Move the downloaded `KxNotifyUtils.exe.new` to the original path
3. Start the new executable, watch that it does not crash right away, and then exit
4. `.old` is deleted at the next start

Pending records (`steamvr` and `update.notified_version`) are written out before step 3.
Nothing is written after the handover. The config file is written through a temporary file,
so if two processes wrote at the same time, a mixture of partial writes would be placed as the configuration.

If records that could not be written remain, the replacement is not performed.
This side does not write after the handover, so those records would be lost.
The downloaded file stays as it is, so press again once the config file can be written.

If the process started in step 3 crashes, the original process stays in the background.
The executable has already been swapped, so the next start gives the new version.
Only the moment right after startup is watched, not the whole way until it settles into the background.

The path of the executable does not change, so the manifest registered with SteamVR does not need to be rewritten.

Just before replacing, the sha256 is verified once more.
This keeps something corrupted between the download and the next start from being placed as the executable.
If verification fails, the downloaded file is discarded and the app starts normally. Pressing again downloads it again.

The downloaded file is also discarded when it is not newer than the running version.
The executable may have been replaced by hand with a newer version while the download sat unused.

If either the move aside or the move into place fails, what was moved aside is put back and the app starts normally.
The downloaded file is discarded. The same file would only fail repeatedly, and it can be downloaded again.

Only when putting it back fails as well is the handling different.
The executable is then not at its proper path, so the downloaded file is not discarded.
Discarding it would leave the `.old` that could not be put back as the only material for recovery.
A balloon tells you, and the recovery steps are written to the log.

**Once in this state, neither download nor apply is offered.**
Applying again would delete the recovery material in the cleanup of `.old`, which is the first thing the replacement does.
Update operations stay stopped until either `.old` or `.new` is put back by hand at the location of the executable.

If the app quits during a download, only the partial `.new` remains, because the record is written after the download finishes.
A state where only one of the two remains is cleaned up at the next start.

If the cleanup after a completed replacement (deleting the record) fails, the replacement is still treated as a success.
The executable has already been swapped, and the leftover record is cleaned up at the next start.

If the restart for applying now fails, you are not prompted to download again.
The replacement itself is done, and the next start gives the new version.

If `channel` is changed during a download, the downloaded file is discarded.
The replacement runs at the next start, and leaving the file would install a prerelease after `stable` was chosen again.
Applying the setting triggers a check on the new channel, so you can download again if needed.

The same applies when `channel` is changed after a download finishes and the app is restarted: the file is checked against the current channel just before replacing and discarded.
`stable` covers only what was judged to be a stable release at the time of download. `test` covers both.
The judgment uses both the tag format and GitHub's prerelease flag, the same criteria as the update check.
The flag exists only in the API response, so it is kept in the record at the time of download.

"Apply and restart" stops when the settings window has unsaved changes.
The restart would lose the draft, so save or close the window and press again.

## sleep

Settings for not showing notifications while you sleep ([#54](https://github.com/limit7412/KxNotifyUtils/issues/54)).
When you sleep in VR, a notification in the HMD wakes you with its light and sound.
Notifications are not relayed while you are judged to be asleep.
Whether you are asleep is decided by three things: a fixed time range (the schedule), the sleep mode started from the tray, and the sleep mode of [OyasumiVR](https://github.com/Raphiiko/OyasumiVR).
Relaying stops if any one of them indicates sleep.

- **manual_duration_h**: How long "Start sleep mode" in the tray stops relaying. Specify 1 to 24. The default is `8`.
- **schedule.enabled**: Whether to treat a fixed time range as sleep. The default is `false`.
- **schedule.start**: The start of the range, written as `HH:MM` in 24-hour notation. The default is `01:00`.
- **schedule.end**: The end of the range, written the same way as `start`. The default is `08:00`.
- **oyasumivr.enabled**: Whether to treat the time OyasumiVR is in sleep mode as sleep. The default is `false`.
- **oyasumivr.poll_interval_s**: The interval (seconds) at which OyasumiVR's sleep mode is checked. Specify 1 to 60. The default is `5`.

Times are judged in Windows local time.
The range includes `start` and does not include `end`.
If `start` is later than `end`, the range crosses midnight, so you can write `23:00` to `07:00`.
`start` and `end` cannot be the same time. To stop all day, use the pause in the tray menu.
The times are validated even while `enabled` is `false`, because they are used as they are once it is enabled.

"Start sleep mode" in the tray menu is for days when your bedtime differs from the schedule.
When the schedule is disabled, it stops relaying for `manual_duration_h` hours.
When the schedule is enabled, it stops until the next end time instead of for that length, because the time you intend to wake up is written in `end`.

While asleep, the menu shows "End sleep mode".
If relaying was stopped by sleep mode, this ends it.
If it was stopped by the scheduled range, notifications are relayed until that range ends. Use it when you wake up in the middle of the night and want to see notifications.
Relaying stops again in the next night's range.
If it was stopped by OyasumiVR's sleep mode, notifications are relayed until sleep mode ends, and relaying stops again the next time sleep mode starts.
Sleep mode and the relay state restored by ending it are not written to the config file and are lost when the app quits.

The OyasumiVR integration only reads the sleep mode of the OyasumiVR running on the same PC and does not change OyasumiVR's state.
Sleep mode changes are checked every `oyasumivr.poll_interval_s`, so following them can lag by that much.
While OyasumiVR is not found, or after it has quit, notifications are relayed as if you were not asleep.
How OyasumiVR is found and what to check when it is not are in the [setup guide](setup.en.md#7-integrate-with-oyasumivr).

Notifications keep being checked while relaying is stopped, and those that arrive are discarded.
They remain in the Windows notification center, so you can look at them after waking up.
Checking is not stopped so that the notifications that piled up are not all sent at once on resuming.
For service status too, a state that changed while stopped is not reported.
The previous state used for comparison keeps being updated while stopped, so even if an outage is still going on when you wake up, no notification appears until the state next changes.
If that outage recovers later, the recovery notification appears.

Test notifications are not stopped.
While relaying is stopped for sleep, the tray tooltip says so.

## log_level

Specify one of `trace`, `debug`, `info`, `notice`, `warn`, `error`, `fatal`, `none`.
The default is `info`.

At `info`, startup and exit, sink connections and disconnections, registration operations and the number of notifications relayed per minute are recorded.
Adding `debug` also records the `app_id` and title of relayed notifications.
Bodies tend to contain personal information, so they are not recorded even at `debug`.

## language

Specify one of `auto`, `ja`, `en`.
The default is `auto`, which uses `ja` when the Windows display language is Japanese and `en` otherwise.

A change takes effect at the next start.
The screens are built once at startup and do not follow a switch while running.

This setting changes the tray menu and balloons and the display of the settings window.
The following are not affected.

- **The content of relayed notifications**: The title and body are strings created by the watched app and are carried as they are.
- **Logs**: They are records for developers and stay in Japanese.
- **Configuration validation errors**: The individual reasons shown in dialogs such as "Cannot save" stay in Japanese. The same strings are written to the log, and translating them would make the log mixed-language. Separating the two will be done separately ([#4](https://github.com/limit7412/KxNotifyUtils/issues/4)).

## When the config file could not be read

If the JSON is broken or does not pass validation, the app starts with the initial configuration and says so in the tray.
The config file is not rewritten in this case and is left as it is.

Overwriting the unreadable content with the initial configuration would lose the rules and everything else before the user could fix it.
Operations in which the app writes records back, such as registering auto-launch, also write nothing during this time and only apply to the running behavior.

## Records the app writes back, and manual edits

The `steamvr` section and `update.notified_version` are written by the app without any user operation.
The SteamVR sync runs at startup and on every retry, and the update check at startup and every 24 hours.

What you wrote by hand is not lost even if these run while you are editing.
The base for writing back is read from the config file each time, and only the records are replaced before writing.
The whole file is never replaced with the configuration in memory.

However, the content that was read is not applied to the running behavior.
This keeps the app from switching on its own to something that is still being edited.
To put what you wrote into effect, choose "Reload config" in the tray menu as before.

If the configuration that was read is broken or does not pass validation, the write-back itself is skipped.
This avoids adding only the records to a file that is being fixed and freezing it in an invalid state.
The same goes for when the file could not be read at startup: during this time nothing is written and the records are only applied to the running behavior.
If applying were stopped as well, the auto-launch registration would never be settled and the retries would never stop.

The app remembers records it could not write, and writes them again every 60 seconds and just before exiting.
Once the config file is fixed, they are written back then.
The registration or unregistration with SteamVR itself is not redone. The operation is already done, and what remains is only recording it in the configuration.

There are two ways to fix it.

- Fix the config file by hand and choose "Reload config" in the tray menu.
- Check each item in the settings window and press "Save". This save replaces the file that could not be read.
