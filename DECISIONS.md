# DECISIONS.md

Architectural decisions and rejected alternatives for MouseScope. One entry per
significant decision; file-level changes are tracked by Git.

---

## [26-06-02] Three-tab host app with installer and System Status

**Type:** architecture
**Status:** completed

### Context
A chain of incidents (stale agent running old code, leftover launchd registration,
missing Input Monitoring, an unsigned copy in `/Applications/`) was hard to diagnose
because the host app exposed only a single enable/disable view with no visibility into
the agent's real state.

### Decision
Rebuild the host UI as a three-tab app (`Setup` / `System Status` / `Settings`) driven
by an `@Observable` `AgentInstaller`. The installer copies the build to
`/Applications/` and relaunches, registers via SMAppService, and gathers an off-main-actor `SystemStatusSnapshot` (bundle presence,
agent-executable hash installed vs. running, SMAppService status, agent running via
`launchctl list`, stale/duplicate jobs with cleanup, Input Monitoring + Accessibility).

### Alternatives Considered
- Keep the single `ContentView` enable/disable + manual `cp -R` install (documented
  previously): rejected — it provided no diagnostics and the manual copy was the source
  of the stale-binary and unsigned-bundle incidents.
- A separate diagnostics CLI script: rejected — the checks must run with the app's TCC
  identity and be one click away for the user.

### Consequences
- New files: `AgentInstaller.swift`, `SetupView.swift`, `SystemStatusView.swift`,
  `SettingsView.swift`. `Combine` and `import AppKit` removed (OSLog/`@Observable`/
  `/usr/bin/open` instead).
- Each past failure mode now has a visible green/orange signal.

---

## [26-06-02] Unify bundle identifiers under com.adlerscope.mousescope.*

**Type:** convention
**Status:** completed

### Context
Identifiers were inconsistent across the project: committed (but unwired) `Info.plist`
used `com.mousescope.*`, the real app was `com.adlerscope.MouseScopeApp`, the agent had
no explicit id, and the LaunchAgent label was `com.adlerscope.agent`.

### Decision
Standardize on `com.adlerscope.mousescope.app` (app) and `com.adlerscope.mousescope.agent`
(agent label + plist name + logger subsystem). Remove the unused `Info.plist`/
`.entitlements` files and the orphaned empty "MouseScope" tool target.

### Alternatives Considered
- Keep `com.adlerscope.agent` (least churn): rejected — inconsistent namespace.
- Adopt `com.mousescope.*` from the dead plists: rejected — most churn, contradicted the
  running setup.

### Consequences
- Renaming the agent label created a *new* TCC identity (Accessibility/Input Monitoring
  must be re-granted) and left the old launchd job running until booted out — the
  System Status "stale jobs" cleanup exists to catch exactly this.

---

## [26-06-02] Gate the event tap on Input Monitoring; scope scroll inversion to the wheel

**Type:** convention
**Status:** completed

### Context
Installing the `CGEventTap` while Input Monitoring was not granted caused the tap to be
disabled by timeout repeatedly, freezing all input every few seconds. Separately,
inverting vertical scroll on continuous trackpad events (incl. Continuity) broke the
synthetic momentum phase and snapped content back.

### Decision
- Call `ensureInputMonitoringAccess()` (preflight `CGPreflightListenEventAccess()`,
  request, then poll) before `CGEvent.tapCreate`; never install the tap without the
  permission.
- Invert vertical scroll only when `kCGScrollWheelEventIsContinuous == 0` (mouse wheel);
  leave trackpad scroll untouched.

### Alternatives Considered
- Rely on `tapCreate` returning nil: rejected — it succeeds without the permission and
  then freezes input.
- Invert all scroll and accept the trackpad regression: rejected.

### Consequences
- Missing Input Monitoring degrades to "agent waits" instead of "system freezes".
- Mouse wheel stays inverted; trackpad behaves natively.

---

## [26-11-03] Control-scroll zoom as a synthesized magnify gesture

**Type:** architecture
**Status:** completed

### Context
Control + mouse wheel should zoom Preview (and any app) the way a trackpad pinch
does: continuously, anchored at the pointer, with a gesture's began / changed /
ended phases, not in the steps of View > Zoom In. Public CoreGraphics API has no
gesture event type or fields; only AppKit documents how a magnify gesture is
received.

### Decision
Swallow Control-only discrete wheel ticks in the existing session tap and post a
magnify gesture with `CGEventTapPostEvent` through the tap's proxy: CGEvent type 29,
field 110 = 8, magnification in double field 113, phase in field 132 (CGGesturePhase
values). These values were read from real trackpad pinches with a listen-only tap;
replayed through `CGEventTapPostEvent` they zoomed Preview in and out around the
pointer. On by default, switchable in the Settings tab.

### Alternatives Considered
- `CGEventPostToPid` to the app under the pointer: rejected — measured, Preview
  never zoomed.
- Sending ⌘+ / ⌘−: rejected — stepped, unanchored, goes to the active app rather than
  the one under the pointer, and ⌥⌘+ collides with the screen zoom shortcut.
- Pressing View > Zoom In through the Accessibility API: rejected — stepped and
  unanchored; AX has no zoom action.
- AppleScript: rejected — Preview has no scripting dictionary of its own.
- Replaying a recorded event template: unnecessary — events built with
  `CGEvent(source:)` and the three fields are recognised as magnify.

### Consequences
- Depends on an undocumented encoding that a macOS update may change; the symptom
  would be Control + wheel doing nothing.
- Control + wheel no longer scrolls in apps without pinch to zoom while the switch is on.
- The Accessibility screen zoom's Control scroll gesture must be off or set to another
  modifier, because the HID layer handles it before any event tap.

---

## [26-12-09] Neutral defaults; gesture button Quit behind a switch

**Type:** convention
**Status:** completed

### Context
MouseScope is published as a public repository. Two defaults were tailored to one
user: the vertical wheel was inverted out of the box (`verticalFactor` −1.0), and the
gesture button always sent ⌘Q, which quits the front app without asking.

### Decision
- A fresh install leaves both wheels native (`verticalFactor` and `horizontalFactor` 1.0).
- The gesture button sends ⌘Q only while `gestureButtonQuitsApp` is true in
  `scroll-config.json` (checkbox in the Settings tab). A config file without the key
  reads it as false; with the switch off the mouse's own ⌘Tab passes through.
- Control-scroll zoom stays on by default: it acts only on Control + the vertical
  mouse wheel and is one checkbox away from off.

### Alternatives Considered
- Keep the old defaults and document them: rejected — a new user would lose work to an
  unexpected ⌘Q.
- Make the whole button table configurable: not needed for the published state; the
  table stays in code (`buttonMappings` in `MouseScopeAgent/main.swift`).

### Consequences
- Existing config files keep their stored factors; only a missing key falls back to
  the new defaults, so an existing user turns the gesture switch on once.
