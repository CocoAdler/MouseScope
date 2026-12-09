# MouseScope

MouseScope remaps the extra buttons of a Logitech MX Master 3 on macOS, scales and
inverts each mouse wheel separately, turns Control + mouse wheel into a smooth
trackpad-style pinch zoom, and shows the mouse's battery state. It is a small SwiftUI
app that installs and supervises a background LaunchAgent; the agent does the work
with a Core Graphics event tap.

![The Settings tab of MouseScope](docs/screenshot.png)

## What it does

- **Button remapping.** Middle button → screenshot of a selection to the clipboard
  (⌘⌃⇧4), back button → Copy (⌘C), forward button → Paste (⌘V). Optionally, the
  gesture button quits the front app (⌘Q); this is off until you turn it on in the
  Settings tab.
- **Scroll speed per wheel.** The vertical wheel and the horizontal thumb wheel each get
  a speed from 0.25× to 5× and an Invert switch. Only the physical mouse wheel is
  changed; trackpad scrolling is left alone.
- **Control + wheel zooms like a pinch.** Holding Control and turning the vertical wheel
  zooms the window under the pointer continuously, around the pointer, in every app
  that supports pinch to zoom (Preview, Photos, Safari, Maps …).
- **Battery.** The System Status tab shows the battery level and charging state the
  mouse reports over Logitech's HID++ protocol.
- **Self-diagnosis.** The System Status tab shows whether the agent is installed,
  registered and running, whether the installed copy matches the build you run, and
  whether the event tap is actually alive, and restarts a running agent whose tap has
  died.

## Requirements

- macOS 26.4 or later.
- Xcode 27.2 or later to build: the project file uses Xcode's JSON project format
  (`project.xcproj`). Built and tested with Xcode 27.3 on macOS 27.2.
- An Apple development team for code signing. macOS will not load an unsigned
  LaunchAgent.
- Tested with a Logitech MX Master 3 over Bluetooth. Button remapping and scroll speed
  work with other mice that report the same buttons; the gesture button and the
  battery readout work only for the MX Master 3 over Bluetooth (vendor ID `0x046D`,
  product ID `0xB023`).

## Permissions

The agent, `MouseScopeAgent` inside the app bundle, needs two permissions under
System Settings → Privacy & Security:

| Permission | Why |
|---|---|
| **Input Monitoring** | Receive mouse, wheel and key events in the event tap, and the mouse's HID++ battery replies. |
| **Accessibility** (on macOS 27: **Device Control and Data Access**) | Change, block and post events (remapped buttons, scaled scrolling, the zoom gesture). |

Add `/Applications/MouseScopeApp.app/Contents/MacOS/MouseScopeAgent` to both lists
(the **+** button accepts a path with ⌘⇧G). MouseScope must also be allowed under
General → Login Items & Extensions (on macOS 27 in the list Background App Activity).
Permissions granted
while the agent is already running take effect only after a restart of the agent
(System Status tab → Restart agent).

The agent never installs its event tap before Input Monitoring is granted: a tap
without it is switched off by the system again and again, and input stalls each time.

## Build and install

1. Clone the repository and create `signing.local.xcconfig` next to
   `signing.xcconfig` with your ten-character team ID (Membership details at
   developer.apple.com/account):

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```

   The file is ignored by git. Set the team there rather than in Xcode's Signing &
   Capabilities, which would write it into the project file.
2. Open `MouseScope.xcodeproj`, select the scheme **MouseScopeApp** and run it (⌘R).
3. In the **Setup** tab click **Install & Relaunch**. The app copies itself to
   `/Applications/MouseScopeApp.app` and reopens from there; the LaunchAgent must live
   at a stable, signed location.
4. Click **Enable** to register the agent with the system.
5. Grant Input Monitoring and Accessibility (Device Control and Data Access on macOS 27;
   see above). The **System Status** tab
   shows both and links to the panes; when everything is green, the event tap row
   reads **Active**.

To update, build and run the new version and click **Install & Relaunch** again, then
**Restart agent** in the System Status tab: a running agent keeps its old code until it
restarts. The row **Agent executable hash** compares the agent in `/Applications` with
the one in the app you are running; it does not look at the agent process.

Logs: `log stream --predicate 'subsystem == "com.adlerscope.mousescope.agent"'`.

## Button mapping

| Button | Action | Shortcut |
|---|---|---|
| Middle button (button 3) | Screenshot of a selection | ⌘⌃⇧4 |
| Back thumb button (button 4) | Copy | ⌘C |
| Forward thumb button (button 5) | Paste | ⌘V |
| Gesture button | Quit the front app, only with the switch on | ⌘Q |

To change it, edit `buttonMappings` in `MouseScopeAgent/main.swift`. The key is the
event tap's zero-based button number (middle = 2, back = 3, forward = 4), the value a
virtual key code with modifier flags (`kVK_ANSI_C` = 8 in HIToolbox's `Events.h`, for
example). The texts in `SettingsView.swift` and the footer in `SetupView.swift` describe
the table and should follow it. Rebuild and update as above.

## Settings file

The Settings tab writes `~/Library/Application Support/MouseScope/scroll-config.json`;
the agent rereads it every second.

| Key | Default | Meaning |
|---|---|---|
| `verticalFactor` | `1.0` | Vertical wheel speed; a negative value inverts it. |
| `horizontalFactor` | `1.0` | Thumb wheel speed; a negative value inverts it. |
| `ctrlScrollZoom` | `true` | Control + vertical wheel zooms instead of scrolling. |
| `gestureButtonQuitsApp` | `false` | The gesture button sends ⌘Q instead of its ⌘Tab. |

A missing key takes its default.

## How it works

**Event tap.** The agent installs a session event tap (`CGEvent.tapCreate`, head of the
session stream) for the extra mouse buttons, key presses, modifier changes and the
scroll wheel. A remapped button is swallowed and replaced by the posted shortcut; every
other event is handed back unchanged or with scaled wheel deltas.

**Scroll speed.** Only discrete wheel events (`scrollWheelEventIsContinuous == 0`) are
scaled: the line delta, the fixed-point delta and the pixel delta of the axis. A line
delta never rounds to zero, so a slow factor cannot swallow a wheel click. Trackpad
scrolling is left untouched, because scaling it mid-gesture breaks its momentum phase.

**Pinch zoom.** Core Graphics has no public API for gesture events. MouseScope builds
them from the values a real trackpad pinch carries, read with a listen-only event tap:

| Field | Value |
|---|---|
| Event type | `29` (AppKit turns it into `NSEvent.EventType.magnify`) |
| Integer field `110` (gesture subtype) | `8` = magnify |
| Double field `113` | magnification of this event |
| Integer field `132` (phase, `CGGesturePhase` values) | `1` began, `2` changed, `4` ended |

The wheel tick with Control is swallowed. Each detent adds 0.08 to a pending
magnification, which a 16 ms timer hands out in changed events of 35 % of the remainder,
close to the rate of a real pinch. The gesture is anchored at the pointer position of
the first detent and ends when Control is released or after 250 ms without a detent.
The events are posted with `CGEventTapPostEvent` through the tap's own proxy, so they
enter the event stream where real gestures do and reach the view under the pointer;
posting them to the application's process instead does not zoom.

**Gesture button.** The MX Master 3 that MouseScope was built with reports its gesture
button as ⌘Tab on its keyboard interface. An `IOHIDManager` watches that interface
alone (vendor ID `0x046D`, product ID `0xB023`) for the Tab key and marks the press, so
⌘Tab on the real keyboard is never mistaken for it; with the switch on, the tap
replaces the mouse's ⌘Tab with ⌘Q.

**Battery over HID++ 2.0.** macOS exposes no battery for this mouse over Bluetooth in
IOKit, so the agent talks Logitech's HID++ 2.0 protocol to the device: it asks the root
feature for the index of feature `0x1000` (BatteryLevelStatus), then queries that
feature on connect and every five minutes, with long reports (report ID `0x11`, device
index `0xFF`). The reading goes to `mouse-battery.json` beside the settings file, where
the app reads it.

**SMAppService.** The LaunchAgent's property list sits inside the app bundle
(`Contents/Library/LaunchAgents/com.adlerscope.mousescope.agent.plist`, `RunAtLoad`,
restart on failure). The app registers it with `SMAppService.agent(plistName:)`, which
is why the app installs itself into `/Applications` first.

**Heartbeat and self-healing.** A process can run while its event tap is dead, for
example when it started before its permissions took effect. Every five seconds the
agent writes `agent-heartbeat` with a timestamp, whether its tap is enabled, and when an
event last arrived, and switches a disabled tap back on. The app counts a heartbeat
older than 15 seconds as a dead tap and, when the System Status tab refreshes, restarts
the agent with `launchctl kickstart -k`, at most once every 30 seconds.

## Known limits

- The gesture encoding is undocumented. A macOS update can change it; Control + wheel
  would then do nothing.
- The battery level comes in coarse steps (100, 20, 5 and 0 have been seen). The
  MX Master 3 offers no finer battery feature over Bluetooth; while charging it reports
  0 with a charging status. Other mice, and the MX Master 3 through a Logitech receiver,
  show no battery.
- The gesture button is recognised by the ⌘Tab it sends, and only on the MX Master 3
  over Bluetooth (product ID `0xB023`). Other mice, or one that sends something else
  for the button, get no ⌘Q.
- If Accessibility → Zoom → "Use scroll gesture with modifier keys to zoom" is set to
  Control, the system zooms the whole screen before any event tap sees the wheel; turn
  it off or choose another modifier.
- While the zoom switch is on, Control + wheel no longer scrolls in apps without pinch
  to zoom.
- The button table lives in code; there is no editor for it in the app.
- The app and the agent run without the App Sandbox and share their files in
  Application Support. There is no notarized download: build it yourself.

Logitech and MX Master are trademarks of Logitech. MouseScope is not affiliated with
Logitech.

## License

MIT — see [LICENSE](LICENSE).
