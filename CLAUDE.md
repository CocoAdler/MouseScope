---
name: CLAUDE.md
description: macOS LaunchAgent mouse-button remapper for the Logitech MX Master 3 and similar mice, with a SwiftUI host app
metadata:
  created: 2026-02-23T01:00:00.000+01:00
  modified: 2026-12-09T19:32:11.753+01:00
---

## Overview

MouseScope is a macOS LaunchAgent-based mouse button remapper for Logitech MX Master 3 (and similar mice). It replaces tools like Karabiner-Elements for mouse button remapping.

---

## Public Repository

This repository is public on GitHub (`CocoAdler/MouseScope`, MIT license) by deliberate
decision — the exception to the rule that own projects stay private. Consequences:

- Nothing personal goes into tracked files or commit messages: no home-directory or
  volume paths, host names, session links, e-mail addresses other than the GitHub
  noreply address, and no Apple team ID. The team lives in the untracked
  `signing.local.xcconfig` (see Build and Run).
- This file's header deliberately omits `project-dir`, which would encode the local
  checkout path.
- The checkout is excluded from automatic repo syncing; push by hand, `main` only.
- `README.md` is the public documentation; keep it in step with this file.

---

## Architecture

```
MouseScope/
├── MouseScopeApp/                  SwiftUI host application (three-tab UI)
│   ├── MouseScopeAppApp.swift          App entry (WindowGroup → ContentView)
│   ├── ContentView.swift               TabView: Setup / System Status / Settings
│   ├── AgentInstaller.swift            @Observable engine: install/relaunch, SMAppService, diagnostics
│   ├── ScrollSpeedConfig.swift         Shared config type (both targets): signed per-wheel factors, Control-scroll zoom and gesture-button switches + JSON load/save
│   ├── ScrollSettingsStore.swift       @Observable store backing the Scroll Speed and Zoom UI; persists to scroll-config.json
│   ├── MouseBatteryStatus.swift        Shared type (both targets): mouse battery reading + JSON load/save
│   ├── SetupView.swift                 Install & Relaunch, Enable/Disable
│   ├── SystemStatusView.swift          Diagnostics (hash, registration, jobs, permissions, mouse battery)
│   ├── SettingsView.swift              Button mappings + gesture switch + scroll speed + zoom switch + permission links
│   └── LaunchAgents/
│       └── com.adlerscope.mousescope.agent.plist   LaunchAgent configuration
└── MouseScopeAgent/                Background daemon
    ├── main.swift                  CGEventTap + IOHIDManager remapper
    ├── ZoomGesture.swift           Control + wheel → synthesized magnify gesture (see Control-Scroll Zoom)
    └── BatteryMonitor.swift        HID++ mouse-battery reader; publishes mouse-battery.json
signing.xcconfig                    Project-level config for both targets; includes the untracked signing.local.xcconfig
README.md, LICENSE                  Public documentation, MIT license
```

The host UI is an `@Observable` `AgentInstaller` (no Combine) shared across three
tabs. The project file is Xcode's JSON format (`MouseScope.xcodeproj/project.xcproj`).
Source folders are synchronized groups, so new files are picked up without editing
the project file — the exception is the two **shared** types `ScrollSpeedConfig.swift`
and `MouseBatteryStatus.swift`, which live in `MouseScopeApp/` but are also members of
the **agent** target (single source of truth for the config/battery wire formats),
wired via a `membership-exceptions` entry on the `MouseScopeApp` folder. Both are
marked `nonisolated` because the app target compiles MainActor-isolated by default
and the agent does not.

---

## Key Technologies

| Technology | Purpose |
|------------|---------|
| **SMAppService** | macOS 13+ API for managing LaunchAgents from app bundles |
| **CGEventTap** | Intercept and block/modify input events (requires Accessibility + Input Monitoring) |
| **IOHIDManager** | Read raw HID device events (gesture button detection) and send/receive HID++ reports (battery) |
| **HID++ 2.0** | Logitech's proprietary protocol; the only source of the mouse battery over BLE (see Mouse Battery) |
| **LaunchAgent** | Background daemon managed by launchd |
| **CGPreflightListenEventAccess** | Checks Input Monitoring before installing the tap (see Permissions) |
| **CGEventTapPostEvent** | Injects the synthesized magnify gesture at the tap's position in the event stream (see Control-Scroll Zoom) |

The tap callback returns a passed-through event with `Unmanaged.passUnretained`: the
event belongs to the caller (`CGEventTapCallBack`), and `passRetained` there leaks
every event that passes the tap.

---

## Button Mappings

Configured in `MouseScopeAgent/main.swift`:

| Button | CGEventTap Index | Action | Key Code |
|--------|------------------|--------|----------|
| Button 3 (Middle) | 2 | Screenshot (⌘⌃⇧4) | 21 |
| Button 4 (Thumb Back) | 3 | Copy (⌘C) | 8 |
| Button 5 (Thumb Forward) | 4 | Paste (⌘V) | 9 |
| Gesture Button | — | Quit (⌘Q), only while the gesture switch is on | 12 |

CGEventTap uses 0-indexed button numbers for `otherMouse` events (Button 3 = index 2).

The gesture button reaches macOS as ⌘Tab from the mouse's keyboard collection. An
`IOHIDManager` matching only the MX Master 3's keyboard interface (VID `0x046D`, PID
`0xB023`, Generic Desktop/Keyboard — a manager matching every keyboard also fires on
the real keyboard's Tab) sets `gestureButtonPressed` while Tab is down, and the
tap replaces that ⌘Tab with ⌘Q — only when `gestureButtonQuitsApp` is true in
`scroll-config.json` (Settings tab checkbox; a missing key reads as false). With the
switch off the ⌘Tab passes through unchanged.

---

## Scroll Speed

Each wheel has a **signed speed factor** — magnitude scales speed, a negative sign
inverts direction (so inversion is just `factor < 0`, not a separate flag):

- **Vertical main wheel** → scroll Axis1, `verticalFactor` (default `1.0` =
  native)
- **Horizontal thumb wheel** → scroll Axis2, `horizontalFactor` (default `1.0` =
  native)

The factors are user-adjustable in the **Settings tab** (per-wheel slider 0.25×–5×
+ Invert toggle). The app writes them to `~/Library/Application Support/MouseScope/scroll-config.json`
(`ScrollSpeedConfig`, the single source of truth shared by both targets); the agent
re-reads that file on a **1 s `CFRunLoopTimer`** (same run loop as the tap callback,
so the swap is race-free) and applies them in `applyScrollFactor`.

Scaling is restricted to the **discrete mouse wheel** (`kCGScrollWheelEventIsContinuous == 0`).
Continuous trackpad scroll (including the MacBook trackpad over Continuity) is left
untouched — scaling its deltas mid-gesture breaks the synthetic momentum phase and
snaps the content back. The integer line delta is kept at ≥1 tick in the resulting
direction so a sub-1× factor never drops a physical wheel click.

---

## Control-Scroll Zoom

Holding **Control alone** and turning the **vertical mouse wheel** zooms the window
under the pointer like a two-finger trackpad pinch: continuous, anchored at the
pointer, with the began → changed → ended sequence apps expect from a real gesture.
It works in every app that supports pinch to zoom (Preview, Photos, Safari, Maps …).
The switch `ctrlScrollZoom` in `scroll-config.json` (Settings tab → Zoom, default on)
turns it off; the agent picks the change up with the scroll factors.

`main.swift` swallows the matching wheel event (discrete wheel, Control without
Shift/Option/Command, non-zero line delta) **before** `applyScrollFactor`, so the
speed factors and inversion never affect zooming. `ZoomGesture.swift` turns the ticks
into gesture events:

- **Encoding — not public API.** CoreGraphics declares no event type or fields for
  gestures. A magnify event is CGEvent type **29** with integer field **110 = 8**, the
  magnification in double field **113**, and the phase in field **132** using
  `CGGesturePhase` values (1 began, 2 changed, 4 ended). AppKit turns it into
  `NSEvent.EventType.magnify`. CGEvent type 30 is *not* magnify (AppKit logs
  "unrecognized type is 30").
- **Delivery.** Events are posted with `CGEventTapPostEvent` through the proxy of the
  agent's own session tap, so they enter the stream where real gestures do and reach
  the view under the pointer. `CGEventPostToPid` to the app does **not** zoom.
- **Shape.** Each detent adds `0.08` to a pending magnification, which a 16 ms
  `CFRunLoopTimer` spreads over several changed events (35 % of the remainder each),
  close to the ~17 ms rate of a real pinch. The gesture ends when Control is released
  (`flagsChanged` is in the tap mask for this), after 250 ms without a detent, when the
  tap is disabled, or when the switch is turned off. The anchor is the pointer
  location at the first detent. Event flags are cleared so apps do not see Control.
- **Direction.** A positive line delta zooms in.

The Accessibility **screen zoom** has its own scroll gesture ("Use scroll gesture with
modifier keys to zoom", Accessibility → Zoom). With Control selected there, the HID
layer turns Control + scroll into a screen-zoom event before any event tap sees it, so
that option must be off or set to another modifier key.

---

## Mouse Battery

macOS exposes **no** battery for the MX Master 3 over Bluetooth LE in IOKit (unlike
the BLE GATT level the Apple widget shows in coarse steps). The only finer
source is Logitech's **HID++ 2.0** protocol spoken directly to the HID device.

`MouseScopeAgent/BatteryMonitor.swift` does this (the agent already holds Input
Monitoring, required to receive the HID++ response reports):

- A dedicated `IOHIDManager` matches the MX Master 3 (VID `0x046D`, PID `0xB023`).
- Per connection it resolves the **0x1000 (BatteryLevelStatus)** feature index via
  the HID++ root feature, then queries it; the agent re-queries every **5 min** and
  immediately on (re)connect.
- The reading (level, next step, charge status) is published to
  `~/Library/Application Support/MouseScope/mouse-battery.json` (`MouseBatteryStatus`,
  shared with the app). The **System Status** tab displays it, treating a reading
  older than 20 min as stale (mouse asleep/disconnected).

**HID++ framing gotchas (macOS):** `IOHIDDeviceSetReport` needs the report id as
**byte 0** of the buffer (`0x11`, then devIdx `0xFF`, featureIndex, funcSw, params);
omitting it makes SetReport succeed but the device never replies. The input report
callback buffer **also** includes the report id as byte 0 (the mouse's own movement
reports arrive as `0x02…` and are ignored).

**Hardware limit:** this mouse supports only the coarse `0x1000` feature over BLE —
`0x1001` (voltage) and `0x1004` (unified, the fine 0–100% on the MX Master 3S) report
"not present". In practice the device reports a handful of coarse levels: **100, 20, 5
and 0** have been seen as the current value. While charging `0x1000` reports level `0` with status `recharging` (shown as
"Charging", not "empty"). A precise percentage is **not obtainable** from this device
over Bluetooth by any method; MouseScope's only gain over the Apple widget is the
charging status and an explicit freshness/unknown state.

---

## Build and Run

1. Put the Apple development team into `signing.local.xcconfig` next to
   `signing.xcconfig` (`DEVELOPMENT_TEAM = <team ID>`; the file is git-ignored). Never
   set the team in Signing & Capabilities — Xcode would write it into the tracked
   project file.
2. Open `MouseScope.xcodeproj` in Xcode and build (⌘B) — must be a **signed** build;
   SMAppService refuses to load an unsigned LaunchAgent ("Codesigning failure").
3. Run MouseScopeApp.
4. **Setup tab → Install & Relaunch** deploys the build to `/Applications/` and
   reopens from there (the agent must live in a stable, signed location).
5. **Setup tab → Enable** registers the LaunchAgent via SMAppService.
6. Grant **Input Monitoring** and **Accessibility** (see Permissions).

> Do not use `xcodebuild ... CODE_SIGNING_ALLOWED=NO` for the copy that lands in
> `/Applications/` — the resulting unsigned agent cannot be loaded by launchd.

---

## Installation

Installation is handled in-app by `AgentInstaller` (Setup tab), not by manual copy:

- **Install & Relaunch** (`AgentInstaller.installAndRelaunch`): copies the bundle to
  `/Applications/MouseScopeApp.app`, then relaunches from there via `open -n` and exits.
  Registration is deferred to the relaunched copy because SMAppService binds the plist
  of the *current* bundle. An agent that is already running keeps its old code: after an
  update, **System Status → Restart agent** starts the new one.
- **Enable / Disable**: `SMAppService.register()` / `.unregister()`.

---

## Permissions

The agent needs **both** TCC permissions for `MouseScopeAgent`:

| Permission | Why | Pane |
|------------|-----|------|
| **Input Monitoring** | Deliver events to the tap. **Without it the tap is disabled by timeout repeatedly and freezes ALL input every few seconds.** | Privacy & Security → Input Monitoring |
| **Accessibility** | Modify/post events (button remap, scroll speed/inversion) | Privacy & Security → Accessibility (macOS 27: Device Control and Data Access) |

Path to grant: `/Applications/MouseScopeApp.app/Contents/MacOS/MouseScopeAgent`.

macOS 27 names the Accessibility privacy list **Device Control and Data Access**.
`AgentInstaller.SettingsPane.title` gives the name of the running system, and every
place in the app that names the pane uses it.

To stay safe, `MouseScopeAgent/main.swift` calls `ensureInputMonitoringAccess()`
before `CGEvent.tapCreate`: if `CGPreflightListenEventAccess()` is false it never
installs the tap (which would freeze input), requests access, and polls until granted.

---

## System Status

The **System Status** tab (`SystemStatusView` + `AgentInstaller.gatherSystemStatusSnapshot`)
surfaces, off the main actor, the exact signals that each caused an incident:

- **/Applications bundle** present
- **Agent executable hash** — agent binary in the installed bundle vs. in the running app's bundle (catches a stale `/Applications` copy, not a stale agent process)
- **Agent registration** — SMAppService status
- **Event tap** — the real "is it working" check: reads **Active** only when the agent's
  heartbeat is fresh *and* the tap reports enabled (see Tap Health & Auto-Restart)
- **Agent running** — parsed from `launchctl list`. **Process presence only** — a process
  can be alive with a dead tap, so this is weaker than Event tap
- **launchctl jobs** — stale/duplicate labels from old bundle IDs, with one-click cleanup (`launchctl bootout`)
- **Input Monitoring** / **Accessibility** — TCC state, with links to the panes. These report
  the **host app's** TCC, not the agent's (separate process/identity) — which is why the
  agent-published heartbeat, not these, is the authoritative tap-health signal
- **Mouse battery** — the agent's last HID++ reading (see Mouse Battery). Shows a coarse
  percentage, "Charging", or "Unknown (stale)" when the reading is older than 20 min

---

## Tap Health & Auto-Restart

"Agent running" only means launchd has a process for the label — a process can stay
alive with a **dead event tap**. This happens when the agent is launched *before* its
Accessibility / Input Monitoring grants take effect: macOS applies such grants only to
a process started *after* the grant, and because the agent never crashes, `KeepAlive`
does not restart it. That state once looked identical to a healthy agent and caused an
incident where every button silently fell back to its native behavior.

To make it observable and self-healing:

- **Heartbeat** — the agent writes `~/Library/Application Support/MouseScope/agent-heartbeat`
  every 5 s via a `CFRunLoopTimer` on the tap's run loop (same thread as the tap callback,
  so no shared-state races). It records a timestamp, the tap's `CGEvent.tapIsEnabled`
  state, and when the tap last saw an event. The timer also re-enables the tap defensively
  if it finds it disabled. The host app reads this file (both targets are unsandboxed, so
  the path resolves identically); the **Event tap** row is `Active` only when the heartbeat
  is fresh (< 15 s) and the tap is enabled.
- **Auto-restart** — `AgentInstaller` runs `launchctl kickstart -k` automatically after
  **Enable**, and whenever a status refresh sees "agent running (current build) but
  heartbeat stale/missing" (`autoHealIfNeeded`, guarded to once per 30 s and only for the
  deployed build). A manual **Restart agent** button is always available. A fresh process
  recreates the tap under the current TCC grants.

---

## LaunchAgent

The plist at `Contents/Library/LaunchAgents/com.adlerscope.mousescope.agent.plist` configures:

- **Label**: `com.adlerscope.mousescope.agent`
- **BundleProgram**: `Contents/MacOS/MouseScopeAgent`
- **RunAtLoad**: true
- **KeepAlive**: Restart on non-successful exit

---

## Logging

View agent logs with:

```bash
log show --predicate 'subsystem == "com.adlerscope.mousescope.agent"' --last 5m
```

---

## Common Issues

| Issue | Solution |
|-------|----------|
| Input freezes every few seconds | Grant **Input Monitoring** to MouseScopeAgent (missing permission times out the tap) |
| "Codesigning failure" on Enable | The `/Applications/` copy is unsigned — reinstall a signed build (no `CODE_SIGNING_ALLOWED=NO`) |
| Buttons not remapped | Check the System Status tab: **Event tap** Active, Input Monitoring + Accessibility granted |
| "Agent running" but buttons dead | Tap was created before permissions took effect. System Status auto-restarts on a stale heartbeat; otherwise click **Restart agent** (see Tap Health & Auto-Restart) |
| Stale/duplicate agent after rename | System Status tab → "Clean up stale jobs" (or `launchctl bootout gui/$(id -u)/<label>`) |
| Old behavior persists after update | Agent hash "Out of date" → "Sync to /Applications/". The hash compares the installed bundle with the running app's bundle, not with the agent process: after Install & Relaunch click **Restart agent** so the agent runs the new code |
| Control + wheel zooms the whole screen | Accessibility → Zoom → "Use scroll gesture with modifier keys to zoom" is on with Control; turn it off or pick another modifier |
| Control + wheel scrolls instead of zooming | Settings tab → Zoom switch off, or a second modifier is held (only Control alone zooms) |
| Updated app icon not showing in Dock | First check the bundle: `assetutil --info Contents/Resources/Assets.car` lists the icon renditions it carries. Stale LaunchServices entries for other copies of the app (`lsregister -dump`, old build folders) are removed with `lsregister -u <path>`. The Dock can still show the old icon from the system icon cache (`/Library/Caches/com.apple.iconservices.store`, owned by `_iconservices`) while Finder and Login Items already show the new one |

---

## Navigation

- **Parent:** @../CLAUDE.md
