# Design

[日本語](architecture.md) | English

This document is the first thing to read for anyone who touches the code.
It describes what is where, in which direction dependencies may point, and what to write when adding a source or a sink.

## Two components

The implementation is split in two along the language boundary.

**NotifListenerShim** is a C++/WinRT static library that calls WinRT's `UserNotificationListener` and exposes it as a flat C API.
`nvml_monitor`, which takes NVML measurements on a separate thread, is in the same library.
**The main program** is written in Crystal and handles the tray resident, polling, formatting, sending and the SteamVR integration.

This split is not a split of processes or files.
WinRT is a COM-based ABI, and calling it directly through Crystal's C FFI requires manipulating HSTRINGs, defining vtables and registering asynchronous handlers.
Confining the dependency on WinRT to a C++/WinRT library lets the Crystal side get by with ordinary C function calls.

The shim is linked into the main program at build time and is not distributed as a file of its own.
The distributable is the single file `KxNotifyUtils.exe`.

## Directory layout

```
src/
  main.cr                          composition root (build_sources / build_sinks / dependency injection)
  frame_main.cr                    composition root and commands of the Frame build (for aarch64 Linux)
  notify/                          neutral domain (depends on no other context)
    models.cr                        Incoming, Message, Icon, DisplayHints
    history.cr                       recent history of relayed notifications (kept only in memory)
    repository.cr                    SourceRepository, PostRepository, IconRepository, MessageBuilder, SleepGate
    usecase.cr                       one relay cycle (filter, rule resolution, fan-out)
    template_message_builder.cr      common formatting inherited by each source (template, display time, icon)
  win_notification/                source implementation: Windows notifications
    ffi.cr                           lib declarations of NotifListenerShim
    ffi_client.cr                    ShimClient implementation wrapping the C API
    models.cr                        types for the JSON the shim returns, settings of sources.windows
    repository.cr                    SourceRepository implementation that detects differences
    usecase.cr                       MessageBuilder inheriting the common formatting
  service_status/                  source implementation: outage detection for external services
    models.cr                        types for the feed JSON, settings of sources.service_status
    repository.cr                    SourceRepository implementation that fetches the feed and compares with the previous level
    usecase.cr                       MessageBuilder inheriting the common formatting
  system_health/                   source implementation: system health
    models.cr                        definitions of the bundled rules, settings of sources.system_health
    alert_form.cr                    conversion between settings window input and per-rule settings
    evaluator.cr                     rule evaluation (transitions among normal, measuring duration, alerting)
    rule_status.cr                   current state and measurements per rule, shown in the settings window list
    ffi.cr                           lib declarations of the Win32 APIs used to take measurements
    nvml_ffi.cr                      lib declarations of the NVML polling thread in the shim
    nvml_reader.cr                   NvmlReader implementation that reads NVML measurements from the shim
    nvml_provider.cr                 boundary for reading NVML measurements, and the provider that turns them into metric names
    page_fault_provider.cr           boundary for reading the cumulative hard page fault count, and the provider that turns it into a per-second count
    page_fault_reader.cr             PageFaultReader implementation that reads the cumulative count from NtQuerySystemInformation
    vrcompositor_provider.cr         provider that counts failed waits for GPU work from what was appended to the SteamVR compositor log
    repository.cr                    abstraction of metric providers, and the SourceRepository implementation that returns rules whose state changed
    usecase.cr                       MessageBuilder inheriting the common formatting
  xsoverlay/                       sink implementation: XSOverlay
    models.cr                        notification object and envelope, settings of sinks.xsoverlay
    websocket_repository.cr          sending over WebSocket
    udp_repository.cr                sending over UDP (legacy)
    relay_repository.cr              sending over WebSocket to the relay of the Frame build
    routing_repository.cr            deciding whether to send to the PC or the Steam Frame, and by which route
  frame_relay/                     relay of the Frame build (used by both the PC build and the Frame build)
    models.cr                        shared token, narrowing of the commands let through, greeting right after connecting
    server.cr                        WebSocket server that receives from the PC build and passes to XSOverlay (Frame build)
    discovery.cr                     the side that announces itself over mDNS (Frame build) and the side that searches (PC build)
  frame_install/                   installing the Frame build from the PC build
    models.cr                        stages and kinds of failure, building the commands run on the Frame
    repository.cr                    abstraction of the Devkit service and of the means to run commands on the Frame
    devkit_repository.cr             implementation that calls the Devkit service (login name, key registration) over HTTP
    ssh_repository.cr                implementation that logs in to the Frame with the PC's OpenSSH client
    command_runner.cr                running external commands (without showing a console on Windows)
    usecase.cr                       the steps of finding, pairing and installing
    progress.cr                      progress shown on screen (written by the fiber running the steps, read by the main loop)
  frame_sources/                   source implementation: state of the Frame itself (Frame build)
    battery.cr                       reading the headset battery and deciding when to notify
    sources.cr                       SourceRepository implementation that returns the charge level and its formatting, and the source that leaves notifications to the PC build while it is connected
  desktop_notification/            source implementation: desktop notifications (Frame build)
    models.cr                        desktop settings, the notification read from a Notify call, mapping of body and icon
    nested.cr                        finds the buses of nested desktops (the Plasma that XSOverlay shows) and monitors as many as are found
    png.cr                           converts pixels carried in a notification to PNG
    repository.cr                    the steps of receiving notifications from the session bus (serving as the service, reading by monitoring) and the SourceRepository implementation
    usecase.cr                       MessageBuilder inheriting the common formatting
  dbus/                            D-Bus (used by desktop notifications)
    wire.cr                          building and parsing messages
    connection.cr                    abstraction of a connection to the bus, and the implementation that connects over a UNIX socket
  dashboard/                       SteamVR dashboard tab (used by both the Frame build and the PC build)
    models.cr                        what is shown on screen (cards, rows of recent notifications, setting items) and where can be pressed
    frame_presenter.cr               builds what is shown on screen from the state of the Frame build
    pc_presenter.cr                  builds what is shown on screen from the state of the PC build
    settings_form.cr                 the parts of the settings screen common to both builds (row parts, container of screen values, the Notification defaults and Per-app rules tabs)
    pc_settings.cr                   content of the PC build's settings screen (the same tabs and items as the settings window, draft, saving)
    view.cr                          draws the status page from the content and returns where can be pressed
    view_settings.cr                 the settings page (tabs, rows, paging, buttons in the bottom bar) and the buttons for moving between pages
    view_detail.cr                   the page for the content of one notification (wrapping of title and body, paging)
    icon.cr                          draws the tab icon
    overlaykit.cr                    gives names inside Dashboard to the types of the library that owns the layer under the screen (ovr_overlaykit_cr)
    usecase.cr                       reconnecting, creating the tab, redrawing when the state changes, handling presses
  frame/                           runtime environment of the Frame build
    paths.cr                         locations of settings, logs and units (XDG)
    config.cr                        types of frame.json and reading, writing and validating it, mapping to the shape of the Windows build's configuration
    dashboard_settings.cr            content of the Frame build's settings screen (tabs and items, draft, saving)
    cli.cr                           command line parsing
    systemd.cr                       writing out and registering the user unit
    updater.cr                       updating by replacing the executable (including the trial start)
    update_state.cr                  record of the progress and outcome of an update (update-state.json)
    update_monitor.cr                update state shown on the settings screen, and "Check for updates"
  mdns/
    packet.cr                        building and parsing mDNS packets
  sleep/                           pausing while asleep
    models.cr                        reasons for pausing
    repository.cr                    abstraction of a Signal that reads the sleep state from an external app
    usecase.cr                       SleepGate implementation that combines the inputs and decides whether the user is asleep
  oyasumivr/                       OyasumiVR integration
    models.cr                        types for OSCQuery's HOST_INFO and nodes, integration state
    mdns.cr                          mDNS queries and responses for finding OSCQuery services
    repository.cr                    Signal implementation that discovers the server and reads the sleep mode
  steamvr/                         SteamVR integration
    ffi.cr                           lib declarations and FnTables of openvr_api
    repository.cr                    abstraction of OpenVR calls and writing the vrmanifest
    openvr_repository.cr             implementation that loads openvr_api.dll dynamically
    usecase.cr                       generating the vrmanifest, registering and unregistering, detecting a move
  config/                          configuration
    models.cr                        configuration schema, inheritance resolution of defaults and rules
    repository.cr                    reading and writing the config file
    usecase.cr                       validating, saving, reloading, applying
  runtime/                         runtime environment
    paths.cr                         locations of settings, logs and the vrmanifest
    logging.cr                       daily-rotated logs
    icon_repository.cr               reading and caching icon files
    win32.cr                         Win32 API declarations
    tray.cr                          tray icon and menu
    settings_window.cr               settings editing window built with libui-ng
    history_window.cr                notification history window built with libui-ng
    history_rows.cr                  turns one history entry into the strings for the list and the full text
    frame_install_window.cr          window for installing on the Frame, built with libui-ng
    frame_install_texts.cr           turns progress into the text shown in that window
    scheduler.cr                     polling and checking for the quit event
  error/
    usecase.cr                       logging exceptions and tray notifications
```

The Frame build has a separate entry point (`src/frame_main.cr`) and requires only the files it needs from the same source tree as the Windows build.
A single entry point is not branched with `flag?(:windows)` because the composition root of the Windows build depends on the tray, the settings window and the WinRT shim, and listing only what the Frame build needs makes dependencies easier to follow than removing those one by one with conditions.
What is shared is the notification relay (`notify/usecase`), pausing while asleep (`sleep/usecase`), sending to XSOverlay over WebSocket, outage detection for external services, configuration validation, the update check, logging and the text mechanism.

Notifications flow in the Frame build the same way as in the Windows build.
A notification source inherits `SourceRepository` and returns `Incoming`, and `notify/usecase` processes it in the order of filter, rule resolution, formatting and sending.
The Frame build has three notification sources: desktop notifications (`desktop_notification/`), the battery (`frame_sources/`) and outage detection for external services (`service_status/`).
Only notifications arriving from the PC build do not go through this flow. The PC build has already formatted them, so the relay server (`frame_relay/server.cr`) passes them to XSOverlay as they are.

The config file has a different shape per build (`Config::Root` in `config/models.cr` and `Frame::Config` in `frame/config.cr`).
However, for the items that decide how notifications are handled (filter, defaults, rules, the sleep schedule), the Frame build holds the Windows build's types as they are.
The relay and the validation take a `Config::Root`, so the Frame build maps its own configuration into that shape and passes it (`Frame::Config#to_root`).
`Config::Root` was not used as the Frame build's configuration as it is because it cannot hold the items only the Frame build has (the relay from the PC build, automatic updates), and items only the Windows build has (the record of registration with SteamVR, system health) would appear in the file.

Desktop notifications are read by handling the D-Bus wire format directly (`dbus/`).
libdbus is not used because the dynamic dependencies of the Frame build's executable are limited to glibc (`scripts/build-frame.sh`).
The range used is limited to method calls and their replies, and receiving signals.

For the dashboard tab, the Frame build and the PC build use the same screen (`view.cr`) and the same procedure (`usecase.cr`).
The settings page also shares the row parts and the Notification defaults and Per-app rules tabs (`settings_form.cr`). The per-build classes (`pc_settings.cr`, `frame/dashboard_settings.cr`) pour their own configuration into the values these parts hold, and assemble the configuration from the values when saving.
The layer under the screen (the `Canvas` to draw on, the `OverlayRepository` that puts it out to SteamVR, the laser input) is owned by the shard [ovr_overlaykit_cr](https://github.com/limit7412/ovr_overlaykit_cr). It is the same one KxFrameControllerManager uses. Reconnecting to SteamVR and cleaning up when SteamVR exits are also handled by the library's `DashboardTab`. The layout of the settings page (tabs, paging, bottom bar) is handled by `SettingsPage`, the container of setting values and the helpers for building rows by `SettingsForm`, and scrolling the fields that scroll internally by `Scroller`. This app passes the screen dimensions (`View::SETTINGS_STYLE`) and what to lay out.
Three things differ per build.

| | Frame build | PC build |
|---|---|---|
| What is shown on screen | `frame_presenter.cr` (XSOverlay, the notification relay, the relay from the PC build, the battery) | `pc_presenter.cr` (notification sinks, the relay, system health) |
| Where it draws (the `Canvas` implementation) | The library's `CairoCanvas` (loads libcairo at run time) | The library's `GdiplusCanvas` (GDI+) |
| How it is put out to SteamVR | The library's `OpenVROverlay` (initializes OpenVR itself) | The library's `SharedOpenVROverlay` (borrows the connection of the SteamVR integration) |

What is shown on screen is a sequence of cards (a heading, one line describing the state, good or bad) and a sequence of rows of recent notifications.
The content of the cards differs per build, but the screen draws by looking only at this shape, so adding a card changes nothing on the screen side.

The PC build borrows the connection because OpenVR can be initialized only once per process.
The PC build has already initialized it for registering with SteamVR and detecting its exit (`steamvr/openvr_repository.cr`), and the tab receives only the FnTable of `IVROverlay` from there.
The quit event too is read only by the SteamVR integration, the owner of the connection. If both read it, an event taken out by one would not reach the other.

The PC build passes the screen as a Direct3D 11 texture (`SetOverlayTexture`).
With `SetOverlayRaw`, which passes the pixels as they are, the tab disappears for about one frame on SteamVR for Windows every time the pixels are passed again (reported as screen flicker in 0.2.6-test5).
The PC build's screen is redrawn whenever memory usage or the GPU temperature changes, so it would disappear every few seconds.
One texture is created and rewritten, and the same one keeps being passed.
When the texture cannot be created, or when SteamVR did not accept it, it falls back to `SetOverlayRaw`.
The Frame build stays on `SetOverlayRaw`. Whether the same thing happens on the Frame's SteamVR has not been checked.

The Frame build's tab sets `VROverlayFlags_EnableControlBarClose`. When the pointer is placed on the icon in the row below the dashboard, SteamVR shows a "Close" button, and pressing it delivers `VREvent_OverlayClosed` to the tab.
On receiving this, the app removes the tab, closes OpenVR, and does not show the tab until SteamVR next starts (`frame/standby.cr`). The construction is the same as KxFrameControllerManager.
The resident process is not ended. If it were, it would not come back until the Frame is next started. The unit starts only at login, and a normal exit is not restarted even with `Restart=on-failure`.
Unlike KxFrameControllerManager, only the tab rests, and the notification relay continues. That app's features use the OpenVR connection and stop when the connection is closed, but the relay here does not use OpenVR.
When entering standby, the process ID and start time of vrserver, along with the `boot_id`, are left in a state file (`standby.json`). During standby they are compared every second, and when vrserver is gone or has been replaced by another one, the app goes back to trying to connect to SteamVR.
They are left in a file so that standby continues even if an automatic update restarts the resident process during standby. The `start` command deletes this file and makes the running resident process show the tab again.
Unlike "Quit" in the General tab, this does not take two presses, because the user has already gone through the step of placing the pointer on the icon and then pressing.
It is not shown in the PC build. The PC build starts and ends along with SteamVR, and can be quit from the tray when you want to stop it.

The tab icon is drawn with the same `Canvas` as the screen and passed (`icon.cr`). This avoids adding an image file to the distributable.
This is passed only once when the tab is created, so `SetOverlayRaw` is used.
Building and distribution are handled by `scripts/build-frame.sh`, `scripts/verify-frame.sh`, `scripts/package-frame.sh` and `packaging/`.

Outside `src/` is the status server (`status-server/`).
It is the side that creates and serves the feed JSON that `service_status` reads, and its shard, build and deployment are all separate from the main program.
Its only point of contact with the main program is the shape of the feed JSON, and neither references the other's code.
Its structure is described in `status-server/README.md`.

## Direction of dependencies

The direction of dependencies is fixed as follows.

- `notify` depends on no other context. It does, however, reference the configuration types (`config/models`).
- A source implementation inherits `SourceRepository` and returns `Incoming`.
- A sink implementation inherits `PostRepository` and converts `Message` to its own wire format.
- All `notify/usecase` knows is the set of `SourceRepository`, the per-source `MessageBuilder`, the set of `PostRepository` and the configuration snapshot. It depends on neither XSOverlay nor WinRT nor OpenVR.
- `runtime` only calls usecases and holds no logic.
- FFI `lib` declarations are isolated in the `ffi.cr` within a context and are referenced only by the repository of the same context.

The purpose of these rules is to secure test boundaries and to narrow the range of change when adding something.
By replacing `SourceRepository` and `PostRepository` with test implementations, the filter, the formatting and the fan-out can all be verified without touching a real XSOverlay or real notifications.

## Why the neutral format has two layers

`Notify::Message` is divided into the **core** that has meaning in any sink (`title`, `body`, `icon`, `timeout`, `sound`, `volume`, `source_app`) and the **display hints** that some sinks do not interpret (`height`, `opacity`).

If XSOverlay were the only sink, one layer would be enough.
They are separated so that, when a sink that can express only the core is added, such as a Discord webhook, the adapter can decide to "use only what it can interpret".
Each adapter always reflects the core and uses only the display hints it can handle.

## Why difference detection is on the source side

How to find "the notifications added since last time" differs per source.
For Windows notifications the sets of `id` are compared, but a source that reads a log file would read the appended part, and a source that subscribes to events would hold a buffer.

For this reason, difference detection is part of the contract of `SourceRepository#poll_new` and is confined to the implementation.
If it were placed in the neutral usecase, source-specific knowledge would pile up there every time a source is added.

For the same reason, formatting (expanding the template, calculating the display time, resolving the icon) is also placed in the source-side `MessageBuilder`.
What remains in `notify/usecase` is only the order of the pipeline and the fan-out.

## The relay flow

While paused or while the user is asleep, only polling is done and the notifications obtained are discarded.
Whether the user is asleep is asked of `SleepGate`. notify does not know how sleep is decided; looking at the time and the state of external apps is the job of the sleep context.

Each new notification is processed in the following order.

1. **Filter decision**: Following `filter.mode` and `filter.apps`, whether to relay is decided by a prefix match on `app_id`.
2. **Rule resolution**: `rules` are evaluated from the top and the first match is adopted. If nothing matches, `defaults` is used.
3. **Formatting**: `title_template` is expanded and the body is truncated to `max_body_length`.
4. **Deciding the display time**: The specified number of seconds for `fixed`; for `dynamic`, it is calculated from the number of characters and clamped with `min` and `max`.
5. **Deciding the display hints**: The height is decided from whether there is a body and how long it is, and the opacity is taken from the rule.
6. **Deciding the icon**: One of `app`, a built-in icon name or a file path is resolved.
7. **Fan-out**: The assembled `Message` is passed to all enabled sinks.

Even if sending to one sink fails, sending to the other sinks continues, and failures are logged per sink.
Notifications that could not be sent are discarded without being queued.

A notification that reached the fan-out is recorded in `Notify::History` together with the result of sending.
The history only holds the most recent 20 entries in memory and is not written to a file.
The agreement is that notification bodies are not left in the log either, and writing the history to a file would leave the same content on disk.
What is recorded is the title and body before formatting. The formatted body is truncated to `max_body_length` and is not enough for reading it again.
Notifications excluded by the filter, notifications discarded because of a pause or sleep, and test notifications are not recorded.

## Threads and fibers

The resident main loop runs on a single thread.

```
loop do
  process tray messages
  advance libui-ng by one step
  do the polling and check SteamVR events
  sleep for 10 milliseconds
end
```

Messages are read with `PeekMessage` instead of waiting in `GetMessage`, with a short `sleep` in between.
Crystal's fibers switch only cooperatively, so waiting in a blocking Win32 call would keep the fiber that maintains the WebSocket connection from running.
`sleep` returns control to the scheduler, where connection maintenance and reconnection proceed.

As a result of this structure, the tray and the settings window share the same UI thread.
"Coexistence of the libui-ng main loop and the tray", which the specification left undecided, is solved by advancing one step at a time with `uiMainStep(0)` instead of waiting in `uiMain`.

Only the WinRT calls are different.
A synchronous wait on an `IAsyncOperation` cannot be done in an STA, yet fixing the main thread to the MTA would affect tray and shell operations.
So the shim holds one worker thread internally, initializes the MTA there and takes on the WinRT calls.
Seen from the main program, the shim's C API is an ordinary set of functions that are processed serially no matter which thread calls them.

NVML calls are not made on the main thread either.
When an NVIDIA GPU stops responding, NVML calls no longer return, and if they were called from the main loop, the tray and the relay would stop at the moment the GPU stopped.
The shim's `nvml_monitor` holds one polling thread, and the main program reads the last value obtained and the time elapsed since it was obtained, without waiting.
On exit, the end of the polling thread is waited for only one second. Continuing to wait for a thread stuck inside NVML would keep the main program from exiting.
`nvml.dll` is not linked; the one installed by the driver is loaded at run time. It is treated the same as `openvr_api.dll`, and in an environment without it, the app stays resident with the whole provider treated as unavailable.

## Applying configuration

The configuration is held as an immutable snapshot (`Config::Root`), and applying it is done by swapping the snapshot.
One polling cycle reads the snapshot first and then proceeds, so old and new configuration do not mix in the middle of a cycle.

Saving is done only when every item passes validation.
Validation lives in `config/usecase`, and each section of `sources` and `sinks` is delegated to the validation registered by its adapter.
When adding an adapter, register the validation of your own section in `main.cr`.

## Adding a source

1. Create a directory for the new context under `src/`.
2. Write a repository that inherits `Notify::SourceRepository`. Implement `source_id`, `poll_new` and `poll_interval`, and confine difference detection to it.
3. Write a usecase that inherits `Notify::MessageBuilder`. Assemble a `Notify::Message` from the `Incoming` and the resolved rule. If the same formatting as Windows notifications is fine, inherit `Notify::TemplateMessageBuilder` and return only `source_id`.
4. Put the configuration type (`enabled` and its own items) in models and provide `validate`.
5. Assemble it in `build_sources` in `main.cr` and register its validation in `register_validators`.
6. A new key is added to `sources` in the config file. Existing keys do not change.

`notify` and the existing contexts are not touched.

## Adding metrics and rules to system health

System health separates taking measurements from evaluating rules.
All `SystemHealth::Evaluator` receives is pairs of a metric name and a value, and it does not look at where the values came from.
Thanks to this separation, durations, clear thresholds and re-alert intervals can be verified in unit tests outside Windows.

To add a metric, inherit `SystemHealth::MetricProvider` and add it to the sequence passed to `Repository` in `main.cr`.
`sample` is called inside the main loop, so anything that may wait cannot be fetched here.
Something like GPU metrics, whose fetch no longer returns when the GPU stops responding, is taken on a separate thread, and `sample` writes the last value obtained.
A provider that starts a thread implements `start` and `stop`. They are called along with starting and stopping the source and switching `providers`.
A provider that derives its value from the increase since the previous check discards that state in `stop`. This keeps the increase during the stop from being included in the value the next time it starts.

A rule's condition is expressed with one metric and a threshold.
For a rule that combines two metrics, a `SecondaryCondition` is layered on. Alerting requires both conditions, and it clears when either moves away to the clearing side.

To add a rule, add its definition to `SystemHealth::RULES` and add the alert and clear texts to `locales`.
The text keys have the form `notify.system_health.<rule id>.title`, and a spec detects anything forgotten.
The settings window builds a page per rule from `RULES`, so there is no code to add on the screen side.
Add the page's heading, description and threshold names to `locales` under keys such as `settings.health.rule.<rule id>`.
The measurement line shown on the "Current state" page is written in `settings.health.current.<rule id>`.
This line can contain `{value}`, `{threshold}`, `{clear_threshold}`, `{secondary_value}` and `{secondary_threshold}`.

## Adding a sink

1. Create a directory for the new context under `src/`.
2. Write a repository that inherits `Notify::PostRepository`. Always reflect the core of `Message`, and use only the display hints it can handle.
3. Provide the configuration type and `validate`.
4. Assemble it in `build_sinks` in `main.cr` and register its validation in `register_validators`.

## Changes from the specification

Of the points the specification (issue #1) left undecided, those decided in the implementation are listed here.

- **CRT link settings**: The shim is built with the static CRT (`/MT`). At link time, a mismatch of `RuntimeLibrary` is checked between objects that carry that record. Objects generated by Crystal do not carry this record. Only the `ui.lib` distributed by uing and the shim carry it, and `ui.lib` is built with the static CRT. So what the shim has to match is `ui.lib`, not Crystal. Building the main program with `--static` makes the Crystal side require the static CRT (`libcmt.lib`) as well, so all three line up. What the `/NODEFAULTLIB:LIBCMT` that uing adds to the link line removes is the list of default libraries, and the `libcmt.lib` that Crystal passes explicitly by absolute path is not subject to it.
- **Linking to make the exe a single file**: The main program is built with `--static`. Crystal's Windows distribution has both static versions (such as `lib/z.lib`) and import libraries (such as `lib/z-dynamic.lib`) of the dependency libraries, and the compiler first looks for names with `-static` appended under `--static` and `-dynamic` by default. The distribution has no `-static` versions, so `--static` falls to the plain names, that is, the static versions. Without the flag, the exe requires `zlib1.dll` and `libcrypto-3-x64.dll`. Locally Crystal copies those DLLs next to the exe, so it works, and only fails to start once the exe alone is distributed. After the build, CI looks at the actual dependencies with `dumpbin /dependents` and fails if DLLs that assume bundling remain.
- **Static linking of uing**: uing 0.2.0 fetches the static library of libui-ng in postinstall and links it as it is. Neither a fork nor overriding settings was needed.
- **Coexistence of libui-ng and the tray**: Fitted into a single UI thread by calling `uiMainStep(0)` from the main loop. It is not split into a dedicated thread.
- **Cleaning up libui-ng**: `uiUninit` is not called on exit (issue #91). `uiUninit` brings the process down with `abort()` if unfreed allocations remain. The settings window is only hidden on close and not destroyed, so allocations always remain at the time of exit. What `uiUninit` cleans up is cleaned up by the OS when the process ends.
- **OpenVR interface versions**: Fixed to `IVRSystem_026` and `IVRApplications_008`. The order of the FnTables is copied mechanically from `openvr_capi.h`. They are verified with `VR_IsInterfaceVersionValid` at startup, and if that does not pass, the SteamVR integration is disabled and the app stays resident.
- **OpenVR initialization type**: Initialized with `VRApplication_Background`. This is the only type that makes the initialization fail without waking SteamVR when SteamVR is not running. With `VRApplication_Overlay`, SteamVR would start even on a manual launch just to look at the settings (issue #12). What this tool asks of OpenVR is registering the vrmanifest and setting auto-launch, receiving `VREvent_Quit`, and the dashboard tab. The Frame build creates the tab while staying Background, and the PC build uses `IVROverlay_028` with the same type. That the PC build's tab can be created as Background has not been checked on a real device (docs/development.en.md). SteamVR not running appears as the initialization failure `VRInitError_Init_NoServerForBackgroundApp`, so this number alone is not treated as abnormal, and the retry every 60 seconds continues. The `is_dashboard_overlay` written in the vrmanifest is a different thing and is left as it is. It decides how SteamVR classifies the app and treats it for auto-launch, and has nothing to do with the type the app itself passes to `VR_Init`.
- **Registration while SteamVR is not running**: Treated as impossible, and the operation itself cannot be pressed. OpenVR's `IVRApplications` cannot be used unless vrserver is running, and since #12 changed to Background initialization, a manual launch without SteamVR running has become a normal state. The tray menu had long been disabled by `steamvr_available`, but the button in the settings window stayed pressable, and pressing it failed silently with only an error notification. Both are disabled under the same condition. Registration would be possible while it is not running by writing directly to SteamVR's settings files (`manifest_paths` in `appconfig.json` and `autolaunch` in `vrappconfig/<app_key>.vrappconfig`), but this is not adopted. SteamVR holds its settings in memory and writes them back on exit, so anything written while it is running disappears ([ValveSoftware/openvr#1537](https://github.com/ValveSoftware/openvr/issues/1537)). Writing is possible while it is not running, but `appconfig.json` also contains the registrations of other apps, and misreading the format here would drag them down too. Against the danger of writing undocumented private settings files, all that is gained is "being able to register before starting SteamVR".
- **Format differences of openvrpaths.vrpath**: The `runtime` array is the primary source, and a fallback that tries `%ProgramFiles(x86)%\Steam\steamapps\common\SteamVR` when it cannot be read was added.
- **List widget for per-app rules**: A combination of a Table and an edit form. Ordering has meaning, so up and down buttons are provided. It started as a combination of a dropdown and an edit form, but although it is a list the whole was not visible until opened, and the result of pressing the up and down buttons was not visible on the spot, so it was moved to a Table (issue #36). With first-match-wins, the order itself carries the meaning of the configuration, and that order was hidden. The columns are the three of "order / match_app_id / overrides", and which rules are effectively empty can also be seen from the list. The Table is model-based: the number of rows and the cell contents are read from the array of rules that `SettingsWindow` holds, and rows being added or removed are conveyed by notification.
- **Application manifest**: Not embedded from the main program. The Common Controls v6 declaration is in the manifest that uing embeds, and layering the same RT_MANIFEST resource would conflict. DPI awareness is set by calling `SetProcessDpiAwarenessContext` at startup.
- **Embedding THIRD-PARTY-NOTICES**: Taken into the executable with a compile-time `read_file` instead of a `.res`. The destination of the embedding is still the exe, and resource IDs do not have to be managed.
- **Source of outage detection for external services**: Chapter 10 of the specification proposed polling each service's status page directly from the main program, but this was changed to reading only the single feed JSON of the status server (`status-server/`, formerly VRCServiceStatusPanel) (issue #5). It serves each service every minute already judged into four levels, so how to read Statuspage and how to judge synthetic monitoring do not have to be brought into the main program. All that remains on the main program's side is the comparison with the previous level, which fits the contract of `poll_new` as it is. The fetch waits on a separate fiber, and `poll_new` returns empty until it is obtained. Waiting for an HTTP response inside the main loop would stop the tray and the settings screen in the meantime.
- **Thread contract of the shim**: The specification said "call all APIs from the same thread that called `nls_init`", but this was changed so that the shim holds a worker thread internally. The main program may call from any thread.

What remains are the items that can only be checked on a real device.
The coefficient for the display height, how icons look, and whether to suppress rapid consecutive posts from the same app will be decided after seeing the actual display in XSOverlay.
