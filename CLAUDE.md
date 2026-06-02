# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

**Created:** 2026-02-23
**Updated:** 2026-06-02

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
│   ├── SetupView.swift                 Install & Relaunch, Enable/Disable
│   ├── SystemStatusView.swift          Diagnostics (hash, registration, jobs, permissions)
│   ├── SettingsView.swift              Button mappings + permission links
│   └── LaunchAgents/
│       └── com.adlerscope.mousescope.agent.plist   LaunchAgent configuration
└── MouseScopeAgent/                Background daemon
    └── main.swift                  CGEventTap + IOHIDManager remapper
```

The host UI follows the MarkdownQuickLook pattern: an `@Observable` `AgentInstaller`
(no Combine) shared across three tabs. Source folders are Xcode 16 synchronized
groups, so new files are picked up without editing the project file.

---

## Key Technologies

| Technology | Purpose |
|------------|---------|
| **SMAppService** | macOS 13+ API for managing LaunchAgents from app bundles |
| **CGEventTap** | Intercept and block/modify input events (requires Accessibility + Input Monitoring) |
| **IOHIDManager** | Read raw HID device events (for Logitech gesture button detection) |
| **LaunchAgent** | Background daemon managed by launchd |
| **CGPreflightListenEventAccess** | Checks Input Monitoring before installing the tap (see Permissions) |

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

Vertical scroll inversion is restricted to the **discrete mouse wheel**
(`kCGScrollWheelEventIsContinuous == 0`). Continuous trackpad scroll (including the
MacBook trackpad over Continuity) is left untouched — inverting its deltas mid-gesture
broke the synthetic momentum phase and caused the content to snap back.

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
| **Accessibility** | Modify/post events (button remap, scroll inversion) | Privacy & Security → Accessibility |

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
| Updated app icon not showing in Dock | The `/Applications` bundle is stale and/or the icon cache is stale. Re-deploy the current build (Install & Relaunch), then reset the icon cache and restart the Dock (`rm -rf "$(getconf DARWIN_USER_CACHE_DIR)"com.apple.iconservices.store; killall Dock iconservicesagent`) |
