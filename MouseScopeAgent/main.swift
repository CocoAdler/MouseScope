//
//  main.swift
//  MouseScopeAgent
//
//  The LaunchAgent: a session event tap that remaps the extra mouse buttons,
//  scales the mouse wheels and turns Control + wheel into a pinch, plus the
//  heartbeat and config reload timers on the same run loop.
//

import Foundation
import CoreGraphics
import IOKit
import IOKit.hid
import os

// MARK: - Logger

private let logger = Logger(subsystem: "com.adlerscope.mousescope.agent", category: "Remapper")

// MARK: - Keyboard Shortcut Definition

struct KeyboardShortcut {
    let keyCode: CGKeyCode
    let modifiers: CGEventFlags
    let description: String

    init(keyCode: CGKeyCode, modifiers: CGEventFlags, description: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.description = description
    }
}

// MARK: - Button Mappings (CGEventTap numbering: otherMouse starts at button 2)

let buttonMappings: [Int64: KeyboardShortcut] = [
    // Button 3 (middle click) → Cmd+Ctrl+Shift+4 (Screenshot)
    2: KeyboardShortcut(keyCode: 21, modifiers: [.maskCommand, .maskControl, .maskShift], description: "Cmd+Ctrl+Shift+4 (Screenshot)"),
    // Button 4 (thumb back) → Cmd+C (Copy)
    3: KeyboardShortcut(keyCode: 8, modifiers: .maskCommand, description: "Cmd+C (Copy)"),
    // Button 5 (thumb forward) → Cmd+V (Paste)
    4: KeyboardShortcut(keyCode: 9, modifiers: .maskCommand, description: "Cmd+V (Paste)"),
]

// Gesture button mapping (detected via IOHIDManager, replaces the Cmd+Tab the
// mouse sends). Active only while `gestureButtonQuitsApp` is on in the config.
let gestureButtonMapping = KeyboardShortcut(keyCode: 12, modifiers: .maskCommand, description: "Cmd+Q (Quit App)")

// MARK: - State

var gestureButtonPressed = false
var hidManager: IOHIDManager?
var tapPort: CFMachPort?
var lastEventTime: TimeInterval = 0

/// Per-wheel scroll multipliers. Read and written only on the agent's run loop
/// (the tap callback and the timers all fire on one run loop, so accesses are
/// serialized — no locking needed, same reasoning as the heartbeat). A negative
/// factor inverts that wheel; the magnitude scales speed.
var scrollConfig = ScrollSpeedConfig.load()

/// The Control-scroll zoom gesture in progress, if any (see ZoomGesture.swift).
let zoomGesture = ZoomGesture()

/// True when Control is the only modifier held: Control + Shift or Control +
/// Option scroll keeps its ordinary meaning.
func isControlOnly(_ flags: CGEventFlags) -> Bool {
    flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]) == .maskControl
}

// MARK: - Keyboard Event Simulation

func sendKeyboardShortcut(_ shortcut: KeyboardShortcut) {
    logger.info("Sending shortcut: \(shortcut.description)")

    // Key down
    if let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: true) {
        keyDown.flags = shortcut.modifiers
        keyDown.post(tap: .cghidEventTap)
    }

    // Key up
    if let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: shortcut.keyCode, keyDown: false) {
        keyUp.flags = shortcut.modifiers
        keyUp.post(tap: .cghidEventTap)
    }
}

// MARK: - Scroll Speed

enum ScrollAxis {
    case vertical    // Axis1 (Y)
    case horizontal  // Axis2 (X)
}

/// Scale one scroll axis in place by a signed factor (negative = inverted). The
/// smooth-scroll fields are scaled precisely; the integer line delta is rounded
/// but kept at ≥1 tick in the resulting direction, so a sub-1× factor never
/// swallows a physical wheel click on apps that key off the discrete line count.
/// A factor of exactly 1.0 is a no-op (the axis is left untouched).
func applyScrollFactor(_ event: CGEvent, axis: ScrollAxis, factor: Double) {
    if factor == 1.0 { return }

    let lineField: CGEventField
    let fixedPtField: CGEventField
    let pixelField: CGEventField
    switch axis {
    case .vertical:
        lineField = .scrollWheelEventDeltaAxis1
        fixedPtField = .scrollWheelEventFixedPtDeltaAxis1
        pixelField = .scrollWheelEventPointDeltaAxis1
    case .horizontal:
        lineField = .scrollWheelEventDeltaAxis2
        fixedPtField = .scrollWheelEventFixedPtDeltaAxis2
        pixelField = .scrollWheelEventPointDeltaAxis2
    }

    let lineDelta = event.getIntegerValueField(lineField)
    if lineDelta == 0 { return }  // no motion on this axis for this event

    // Scale the smooth-scroll fields precisely.
    event.setDoubleValueField(fixedPtField, value: event.getDoubleValueField(fixedPtField) * factor)
    event.setIntegerValueField(pixelField, value: Int64((Double(event.getIntegerValueField(pixelField)) * factor).rounded()))

    // Line delta: round, but never let a sub-unit factor drop a wheel click.
    let scaled = Double(lineDelta) * factor
    var newLine = Int64(scaled.rounded())
    if newLine == 0 { newLine = scaled < 0 ? -1 : 1 }
    event.setIntegerValueField(lineField, value: newLine)
}

// MARK: - CGEventTap Callback

let eventTapCallback: CGEventTapCallBack = { proxy, type, event, refcon in
    // Handle tap disabled
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        let reason = type == .tapDisabledByTimeout ? "timeout" : "user input"
        logger.warning("Event tap disabled by \(reason, privacy: .public), re-enabling")
        if let tap = tapPort {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        zoomGesture.finish()
        return Unmanaged.passUnretained(event)
    }

    let eventType = type

    // Record that a real event reached the tap, so the heartbeat can report not
    // just "tap enabled" but "tap is actually delivering events" to the host app.
    lastEventTime = Date().timeIntervalSince1970

    // Handle keyboard events (for gesture button Cmd+Tab blocking)
    if eventType == .keyDown || eventType == .keyUp {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        // Check for Cmd+Tab (keyCode 48 = Tab)
        if keyCode == 48 && flags.contains(.maskCommand) && gestureButtonPressed && scrollConfig.gestureButtonQuitsApp {
            if eventType == .keyDown {
                logger.info("Blocking Cmd+Tab from gesture button, sending Cmd+Q instead")
                sendKeyboardShortcut(gestureButtonMapping)
            }
            // Block the original Cmd+Tab
            return nil
        }
    }

    // Releasing Control ends a Control-scroll zoom, as lifting fingers ends a pinch.
    if eventType == .flagsChanged && !event.flags.contains(.maskControl) {
        zoomGesture.finish()
    }

    // Handle mouse events
    if eventType == .otherMouseDown || eventType == .otherMouseUp {
        let buttonNumber = event.getIntegerValueField(.mouseEventButtonNumber)

        if let mapping = buttonMappings[buttonNumber] {
            if eventType == .otherMouseDown {
                logger.info("Button \(buttonNumber + 1) pressed → \(mapping.description)")
                sendKeyboardShortcut(mapping)
            }
            // Block original mouse button event
            return nil
        }
    }

    // Apply per-wheel scroll speed/inversion (discrete mouse wheel only).
    if eventType == .scrollWheel {
        // Continuous scroll (trackpad, including the MacBook trackpad via
        // Continuity/Universal Control) carries a synthetic momentum phase.
        // Scaling those deltas mid-gesture breaks the momentum continuity, which
        // makes the OS interrupt the momentum phase and snap the content back.
        // Restrict scaling to discrete wheel events and leave the trackpad alone.
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous)

        // Control + vertical wheel becomes a pinch for the window under the
        // pointer. The raw line delta is used before the speed factors, which
        // belong to scrolling; the wheel event itself is swallowed.
        if isContinuous == 0 && scrollConfig.ctrlScrollZoom && isControlOnly(event.flags) {
            let lineDelta = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            if lineDelta != 0 {
                zoomGesture.handleWheelTick(lineDelta: lineDelta, at: event.location, proxy: proxy)
                return nil
            }
        }

        if isContinuous == 0 {
            applyScrollFactor(event, axis: .vertical, factor: scrollConfig.verticalFactor)
            applyScrollFactor(event, axis: .horizontal, factor: scrollConfig.horizontalFactor)
        }
    }

    // The event belongs to the caller (CGEventTapCallBack); hand it back without
    // adding a retain, or every passed-through event stays alive.
    return Unmanaged.passUnretained(event)
}

// MARK: - IOHIDManager for Logitech Gesture Button Detection

func setupHIDManager() {
    logger.info("Setting up IOHIDManager for gesture button detection...")

    hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    guard let manager = hidManager else {
        logger.error("Failed to create IOHIDManager")
        return
    }

    // Match only the mouse's own keyboard interface (the gesture button sends
    // keyboard events). Matching every keyboard would treat Tab on a real
    // keyboard as the gesture button and turn its Cmd+Tab into Cmd+Q.
    let matchingDict: [String: Any] = [
        kIOHIDVendorIDKey as String: kMouseVID,
        kIOHIDProductIDKey as String: kMousePID,
        kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
        kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard
    ]

    IOHIDManagerSetDeviceMatching(manager, matchingDict as CFDictionary)

    // Input value callback
    let inputCallback: IOHIDValueCallback = { context, result, sender, value in
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let intValue = IOHIDValueGetIntegerValue(value)

        // Detect Tab key (usage 0x2b) while tracking gesture
        if usagePage == 0x07 && usage == 0x2b {
            if intValue == 1 {
                gestureButtonPressed = true
                logger.debug("Gesture button detected (Cmd+Tab from Logitech)")
            } else {
                gestureButtonPressed = false
            }
        }
    }

    IOHIDManagerRegisterInputValueCallback(manager, inputCallback, nil)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

    let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    if result == kIOReturnSuccess {
        logger.info("IOHIDManager opened successfully")
    } else {
        logger.error("Failed to open IOHIDManager: \(result)")
    }
}

// MARK: - Permission Preflight

/// Installing a CGEventTap while Input Monitoring is not granted causes the system
/// to disable the tap by timeout over and over, which freezes ALL input (trackpad,
/// mouse, keyboard shortcuts) every few seconds. To stay safe, never install the tap
/// until access is confirmed: request it, then poll so the agent recovers on its own
/// the moment the user grants permission — without ever holding up the input system.
func ensureInputMonitoringAccess() {
    if CGPreflightListenEventAccess() {
        return
    }

    logger.error("Input Monitoring not granted. Not installing the event tap (would freeze input). Requesting access...")
    CGRequestListenEventAccess()

    while !CGPreflightListenEventAccess() {
        Thread.sleep(forTimeInterval: 2.0)
    }
    logger.info("Input Monitoring granted. Continuing startup.")
}

// MARK: - Heartbeat

/// The host app cannot read the agent's tap state directly: it is a separate
/// process with its own TCC identity, and "launchd has a process for the label"
/// says nothing about whether the event tap is actually live. A running agent
/// whose tap was created before its permissions took effect looks identical to a
/// healthy one. So the agent publishes a heartbeat the app polls: a fresh file
/// with `tapEnabled == 1` means the run loop is alive and the tap is enabled,
/// and `lastEventTime` shows when an event last reached the tap.
let heartbeatURL: URL = {
    let dir = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MouseScope", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("agent-heartbeat")
}()

func writeHeartbeat(tapEnabled: Bool) {
    let now = Date().timeIntervalSince1970
    let contents = "\(now)\n\(tapEnabled ? 1 : 0)\n\(lastEventTime)\n"
    try? Data(contents.utf8).write(to: heartbeatURL, options: .atomic)
}

/// Fires on the agent's run loop (same thread as the tap callback, so reads of
/// `tapPort`/`lastEventTime` are race-free). Verifies the tap is still enabled,
/// re-enables it defensively if not, and refreshes the heartbeat.
func heartbeatTimerCallback(_ timer: CFRunLoopTimer?, _ info: UnsafeMutableRawPointer?) {
    var enabled = true
    if let tap = tapPort {
        enabled = CGEvent.tapIsEnabled(tap: tap)
        if !enabled {
            logger.warning("Event tap found disabled by heartbeat check; re-enabling")
            CGEvent.tapEnable(tap: tap, enable: true)
            enabled = CGEvent.tapIsEnabled(tap: tap)
        }
    }
    writeHeartbeat(tapEnabled: enabled)
}

// MARK: - Config Reload

/// Polls the shared scroll config on the agent's run loop (same thread as the tap
/// callback, so the swap is race-free). Cheap enough to run every second, which
/// keeps the Settings sliders responsive enough to tune by feel. Logs only on an
/// actual change to avoid filling the log.
func configReloadCallback(_ timer: CFRunLoopTimer?, _ info: UnsafeMutableRawPointer?) {
    let newConfig = ScrollSpeedConfig.load()
    if newConfig != scrollConfig {
        scrollConfig = newConfig
        if !newConfig.ctrlScrollZoom { zoomGesture.finish() }
        logger.info("Config reloaded: vertical=\(newConfig.verticalFactor), horizontal=\(newConfig.horizontalFactor), ctrlScrollZoom=\(newConfig.ctrlScrollZoom), gestureButtonQuitsApp=\(newConfig.gestureButtonQuitsApp)")
    }
}

// MARK: - Main

func main() {
    logger.info("MouseScopeAgent starting...")

    // Log button mappings
    logger.info("Button mappings:")
    for (button, mapping) in buttonMappings.sorted(by: { $0.key < $1.key }) {
        logger.info("  Button \(button + 1) → \(mapping.description)")
    }
    logger.info("  Gesture Button → \(gestureButtonMapping.description) (\(scrollConfig.gestureButtonQuitsApp ? "on" : "off"))")

    // Never install the tap without Input Monitoring — doing so freezes input (see above).
    ensureInputMonitoringAccess()

    // Create event tap for mouse buttons, keyboard (for Cmd+Tab blocking), modifier
    // changes (to end a Control-scroll zoom) and scroll wheel. The scroll wheel is
    // always tapped: the speed factors are read at runtime and can change to a non-1
    // value after launch, so the tap must already be live.
    let eventMask: CGEventMask = (1 << CGEventType.otherMouseDown.rawValue) |
                                  (1 << CGEventType.otherMouseUp.rawValue) |
                                  (1 << CGEventType.keyDown.rawValue) |
                                  (1 << CGEventType.keyUp.rawValue) |
                                  (1 << CGEventType.flagsChanged.rawValue) |
                                  (1 << CGEventType.scrollWheel.rawValue)
    logger.info("Config: vertical=\(scrollConfig.verticalFactor), horizontal=\(scrollConfig.horizontalFactor), ctrlScrollZoom=\(scrollConfig.ctrlScrollZoom), gestureButtonQuitsApp=\(scrollConfig.gestureButtonQuitsApp)")

    guard let eventTap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: eventMask,
        callback: eventTapCallback,
        userInfo: nil
    ) else {
        logger.error("Failed to create event tap. Please grant Accessibility permission.")
        logger.error("Go to System Settings → Privacy & Security → Accessibility (macOS 27: Device Control and Data Access)")
        exit(1)
    }

    let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: eventTap, enable: true)
    tapPort = eventTap

    // Publish tap health on a timer so the host app can distinguish a live tap
    // from a mere running process (see Heartbeat above). A CFRunLoopTimer keeps
    // this on the same thread as the tap callback — no shared-state races.
    writeHeartbeat(tapEnabled: true)
    let heartbeatTimer = CFRunLoopTimerCreate(
        kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 5.0, 5.0, 0, 0, heartbeatTimerCallback, nil
    )
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), heartbeatTimer, .commonModes)

    // Poll the shared scroll config so Settings changes take effect within ~1 s
    // without restarting the agent (see Config Reload above).
    let configTimer = CFRunLoopTimerCreate(
        kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1.0, 1.0, 0, 0, configReloadCallback, nil
    )
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), configTimer, .commonModes)

    // Setup HID manager for gesture button detection
    setupHIDManager()

    // Read the mouse battery over HID++ and publish it for the host app.
    setupBatteryMonitor()

    logger.info("MouseScopeAgent started successfully. Listening for mouse events...")

    // Run the event loop
    CFRunLoopRun()
}

// Start the agent
main()
