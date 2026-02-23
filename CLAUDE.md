# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

**Date:** 2026-02-23

---

## Overview

MouseScope is a macOS LaunchAgent-based mouse button remapper for Logitech MX Master 3 (and similar mice). It replaces tools like Karabiner-Elements for mouse button remapping.

---

## Architecture

```
MouseScope/
├── MouseScopeApp/          SwiftUI host application
│   ├── MouseScopeAppApp.swift   App entry + AgentManager (SMAppService)
│   ├── ContentView.swift        UI for enable/disable/status
│   └── LaunchAgents/
│       └── com.adlerscope.agent.plist   LaunchAgent configuration
├── MouseScopeAgent/        Background daemon
│   └── main.swift          CGEventTap + IOHIDManager remapper
└── Docs/                   IOHIDManager API documentation
```

---

## Key Technologies

| Technology | Purpose |
|------------|---------|
| **SMAppService** | macOS 13+ API for managing LaunchAgents from app bundles |
| **CGEventTap** | Intercept and block/modify input events (requires Accessibility) |
| **IOHIDManager** | Read raw HID device events (for Logitech gesture button detection) |
| **LaunchAgent** | Background daemon managed by launchd |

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

## Build and Run

1. Open `MouseScope.xcodeproj` in Xcode
2. Build the project (⌘B)
3. Run MouseScopeApp
4. Click "Enable" to register the LaunchAgent
5. Grant Accessibility permission to `MouseScopeAgent`

---

## Installation

Copy the built app to `/Applications` for persistence:

```bash
cp -R ~/Library/Developer/Xcode/DerivedData/MouseScope-*/Build/Products/Debug/MouseScopeApp.app /Applications/
```

Then launch from `/Applications/MouseScopeApp.app` and re-enable the agent.

---

## Permissions

The agent requires **Accessibility** permission to intercept input events:

- System Settings → Privacy & Security → Accessibility
- Add: `/Applications/MouseScopeApp.app/Contents/MacOS/MouseScopeAgent`

---

## LaunchAgent

The plist at `Contents/Library/LaunchAgents/com.adlerscope.agent.plist` configures:

- **Label**: `com.adlerscope.agent`
- **BundleProgram**: `Contents/MacOS/MouseScopeAgent`
- **RunAtLoad**: true
- **KeepAlive**: Restart on non-successful exit

---

## Logging

View agent logs with:

```bash
log show --predicate 'subsystem == "com.adlerscope.agent"' --last 5m
```

---

## Common Issues

| Issue | Solution |
|-------|----------|
| Agent not running | Check Accessibility permission |
| Buttons not remapped | Verify agent is enabled (`launchctl list \| grep adlerscope`) |
| Agent exits immediately | Grant Accessibility permission, then re-enable |
| Old agent still running | `launchctl remove com.adlerscope.agent` and re-enable |
