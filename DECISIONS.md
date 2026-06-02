# DECISIONS.md

Architectural decisions and rejected alternatives for MouseScope. One entry per
significant decision; file-level changes are tracked by Git.

---

## [26-06-02] Adopt MarkdownQuickLook installer + System Status pattern

**Type:** architecture
**Status:** completed

### Context
A chain of incidents (stale agent running old code, leftover launchd registration,
missing Input Monitoring, an unsigned copy in `/Applications/`) was hard to diagnose
because the host app exposed only a single enable/disable view with no visibility into
the agent's real state.

### Decision
Rebuild the host UI as a three-tab app (`Setup` / `System Status` / `Settings`) driven
by an `@Observable` `AgentInstaller`, mirroring `projects/apple/MarkdownQuickLook`. The
installer copies the build to `/Applications/` and relaunches, registers via
SMAppService, and gathers an off-main-actor `SystemStatusSnapshot` (bundle presence,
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
