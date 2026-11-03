---
name: CLAUDE.md
description: macOS LaunchAgent mouse-button remapper for the Logitech MX Master 3 and similar mice, with a SwiftUI host app
metadata:
  project-dir: -Users-home-Developer-projects-apple-MouseScope
  created: 2026-02-23T01:00:00.000+01:00
  modified: 2026-11-03T08:55:55.592+01:00
---

## Overview

MouseScope is a macOS LaunchAgent-based mouse button remapper for Logitech MX Master 3 (and similar mice). It replaces tools like Karabiner-Elements for mouse button remapping.

---

## Architecture

```
MouseScope/
├── MouseScopeApp/                  SwiftUI host application (three-tab UI)
│   ├── MouseScopeAppApp.swift          App entry (WindowGroup → ContentView)
│   ├── ContentView.swift               TabView: Setup / System Status / Settings
│   ├── AgentInstaller.swift            @Observable engine: install/relaunch, SMAppService, diagnostics
│   ├── ScrollSpeedConfig.swift         Shared config type (both targets): signed per-wheel factors, Control-scroll zoom switch + JSON load/save
│   ├── ScrollSettingsStore.swift       @Observable store backing the Scroll Speed and Zoom UI; persists to scroll-config.json
│   ├── MouseBatteryStatus.swift        Shared type (both targets): mouse battery reading + JSON load/save
│   ├── SetupView.swift                 Install & Relaunch, Enable/Disable
│   ├── SystemStatusView.swift          Diagnostics (hash, registration, jobs, permissions, mouse battery)
│   ├── SettingsView.swift              Button mappings + scroll speed + zoom switch + permission links
│   └── LaunchAgents/
│       └── com.adlerscope.mousescope.agent.plist   LaunchAgent configuration
└── MouseScopeAgent/                Background daemon
    ├── main.swift                  CGEventTap + IOHIDManager remapper
    ├── ZoomGesture.swift           Control + wheel → synthesized magnify gesture (see Control-Scroll Zoom)
    └── BatteryMonitor.swift        HID++ mouse-battery reader; publishes mouse-battery.json
```

The host UI follows the MarkdownQuickLook pattern: an `@Observable` `AgentInstaller`
(no Combine) shared across three tabs. Source folders are Xcode 16 synchronized
groups, so new files are picked up without editing the project file — the exception
is the two **shared** types `ScrollSpeedConfig.swift` and `MouseBatteryStatus.swift`,
which live in `MouseScopeApp/` but are also members of the **agent** target (single
source of truth for the config/battery wire formats), wired via a
`PBXFileSystemSynchronizedBuildFileExceptionSet` in the project file. Both are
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

---

## Button Mappings

Configured in `MouseScopeAgent/main.swift`:

| Button | CGEventTap Index | Action | Key Code |
|--------|------------------|--------|----------|
| Button 3 (Middle) | 2 | Screenshot (⌘⌃⇧4) | 21 |
| Button 4 (Thumb Back) | 3 | Copy (⌘C) | 8 |
| Button 5 (Thumb Forward) | 4 | Paste (⌘V) | 9 |
| Gesture Button | — | Quit (⌘Q) | 12 |

CGEventTap uses 0-indexed button numbers for `otherMouse` events (Button 3 = index 2).

---

## Scroll Speed

Each wheel has a **signed speed factor** — magnitude scales speed, a negative sign
inverts direction (so inversion is just `factor < 0`, not a separate flag):

- **Vertical main wheel** → scroll Axis1, `verticalFactor` (default `-1.0` =
  inverted at 1×, preserving the app's original behaviour)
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
the BLE GATT level the Apple widget shows in coarse 100/20/0 steps). The only finer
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
"not present". In practice the device quantises its level to **100 / 20 / 0** only
(the `0x1000` "next level" field references 50/5, but those never appear as the
current value — confirmed against both the HID++ channel and the BLE-GATT/Apple-widget
channel). While charging `0x1000` reports level `0` with status `recharging` (shown as
"Charging", not "empty"). A precise percentage is **not obtainable** from this device
over Bluetooth by any method; MouseScope's only gain over the Apple widget is the
charging status and an explicit freshness/unknown state.

---

## Build and Run

1. Open `MouseScope.xcodeproj` in Xcode and build (⌘B) — must be a **signed** build;
   SMAppService refuses to load an unsigned LaunchAgent ("Codesigning failure").
2. Run MouseScopeApp.
3. **Setup tab → Install & Relaunch** deploys the build to `/Applications/` and
   reopens from there (the agent must live in a stable, signed location).
4. **Setup tab → Enable** registers the LaunchAgent via SMAppService.
5. Grant **Input Monitoring** and **Accessibility** (see Permissions).

> Do not use `xcodebuild ... CODE_SIGNING_ALLOWED=NO` for the copy that lands in
> `/Applications/` — the resulting unsigned agent cannot be loaded by launchd.

---

## Installation

Installation is handled in-app by `AgentInstaller` (Setup tab), not by manual copy:

- **Install & Relaunch** (`AgentInstaller.installAndRelaunch`): copies the bundle to
  `/Applications/MouseScopeApp.app`, then relaunches from there via `open -n` and exits.
  Registration is deferred to the relaunched copy because SMAppService binds the plist
  of the *current* bundle.
- **Enable / Disable**: `SMAppService.register()` / `.unregister()`.

---

## Permissions

The agent needs **both** TCC permissions for `MouseScopeAgent`:

| Permission | Why | Pane |
|------------|-----|------|
| **Input Monitoring** | Deliver events to the tap. **Without it the tap is disabled by timeout repeatedly and freezes ALL input every few seconds.** | Privacy & Security → Input Monitoring |
| **Accessibility** | Modify/post events (button remap, scroll speed/inversion) | Privacy & Security → Accessibility |

Path to grant: `/Applications/MouseScopeApp.app/Contents/MacOS/MouseScopeAgent`.

To stay safe, `MouseScopeAgent/main.swift` calls `ensureInputMonitoringAccess()`
before `CGEvent.tapCreate`: if `CGPreflightListenEventAccess()` is false it never
installs the tap (which would freeze input), requests access, and polls until granted.

---

## System Status

The **System Status** tab (`SystemStatusView` + `AgentInstaller.gatherSystemStatusSnapshot`)
surfaces, off the main actor, the exact signals that each caused an incident:

- **/Applications bundle** present
- **Agent executable hash** — installed vs. running build (catches stale binaries)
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
| Old behavior persists after update | System Status tab → Agent hash "Out of date" → "Sync to /Applications/" |
| Control + wheel zooms the whole screen | Accessibility → Zoom → "Use scroll gesture with modifier keys to zoom" is on with Control; turn it off or pick another modifier |
| Control + wheel scrolls instead of zooming | Settings tab → Zoom switch off, or a second modifier is held (only Control alone zooms) |
| Updated app icon not showing in Dock | The `/Applications` bundle is stale and/or the icon cache is stale. Re-deploy the current build (Install & Relaunch), then reset the icon cache and restart the Dock (`rm -rf "$(getconf DARWIN_USER_CACHE_DIR)"com.apple.iconservices.store; killall Dock iconservicesagent`) |

---

## Navigation

- **Parent:** @../CLAUDE.md
