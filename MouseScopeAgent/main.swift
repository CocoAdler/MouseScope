//
//  main.swift
//  MouseScopeAgent
//
//  Created by home on 23.02.26.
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

// Gesture button mapping (detected via IOHIDManager, blocks keyboard Cmd+Tab)
let gestureButtonMapping: KeyboardShortcut? = KeyboardShortcut(keyCode: 12, modifiers: .maskCommand, description: "Cmd+Q (Quit App)")

// MARK: - Configuration

let invertVerticalScroll = true

// MARK: - State

var gestureButtonPressed = false
var hidManager: IOHIDManager?
var tapPort: CFMachPort?
var lastEventTime: TimeInterval = 0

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

// MARK: - CGEventTap Callback

let eventTapCallback: CGEventTapCallBack = { proxy, type, event, refcon in
    // Handle tap disabled
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        logger.warning("Event tap disabled, re-enabling...")
        if let refcon = refcon {
            let tapRef = Unmanaged<AnyObject>.fromOpaque(refcon).takeUnretainedValue() as! CFMachPort
            CGEvent.tapEnable(tap: tapRef, enable: true)
        }
        return Unmanaged.passRetained(event)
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
        if keyCode == 48 && flags.contains(.maskCommand) && gestureButtonPressed {
            if eventType == .keyDown {
                logger.info("Blocking Cmd+Tab from gesture button, sending Cmd+Q instead")
                if let mapping = gestureButtonMapping {
                    sendKeyboardShortcut(mapping)
                }
            }
            // Block the original Cmd+Tab
            return nil
        }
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

    // Handle vertical scroll inversion (discrete mouse wheel only)
    if invertVerticalScroll && eventType == .scrollWheel {
        // Continuous scroll (trackpad, including the MacBook trackpad via
        // Continuity/Universal Control) carries a synthetic momentum phase.
        // Flipping those deltas mid-gesture breaks the momentum continuity, which
        // makes the OS interrupt the momentum phase and snap the content back.
        // Restrict inversion to discrete wheel events and leave the trackpad alone.
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous)
        if isContinuous == 0 {
            // Axis1 = vertical (Y), Axis2 = horizontal (X)
            let scrollDeltaY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            let scrollDeltaYFixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            let scrollDeltaYPixels = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)

            // Only invert vertical (Axis1), not horizontal (Axis2)
            if scrollDeltaY != 0 {
                event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -scrollDeltaY)
                event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -scrollDeltaYFixed)
                event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -scrollDeltaYPixels)
            }
        }
    }

    return Unmanaged.passRetained(event)
}

// MARK: - IOHIDManager for Logitech Gesture Button Detection

func setupHIDManager() {
    logger.info("Setting up IOHIDManager for gesture button detection...")

    hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    guard let manager = hidManager else {
        logger.error("Failed to create IOHIDManager")
        return
    }

    // Match keyboard devices (gesture button sends keyboard events)
    let matchingDict: [String: Any] = [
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

        // Detect Cmd key (usage 0xe3 = Left GUI/Cmd)
        if usagePage == 0x07 && usage == 0xe3 {
            if intValue == 1 {
                // Cmd pressed - could be start of gesture
            }
        }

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

// MARK: - Main

func main() {
    logger.info("MouseScopeAgent starting...")

    // Log button mappings
    logger.info("Button mappings:")
    for (button, mapping) in buttonMappings.sorted(by: { $0.key < $1.key }) {
        logger.info("  Button \(button + 1) → \(mapping.description)")
    }
    if let gesture = gestureButtonMapping {
        logger.info("  Gesture Button → \(gesture.description)")
    }

    // Never install the tap without Input Monitoring — doing so freezes input (see above).
    ensureInputMonitoringAccess()

    // Create event tap for mouse buttons, keyboard (for Cmd+Tab blocking), and scroll wheel
    var eventMask: CGEventMask = (1 << CGEventType.otherMouseDown.rawValue) |
                                  (1 << CGEventType.otherMouseUp.rawValue) |
                                  (1 << CGEventType.keyDown.rawValue) |
                                  (1 << CGEventType.keyUp.rawValue)
    
    if invertVerticalScroll {
        eventMask |= (1 << CGEventType.scrollWheel.rawValue)
        logger.info("Vertical scroll inversion enabled")
    }

    guard let eventTap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: eventMask,
        callback: eventTapCallback,
        userInfo: nil
    ) else {
        logger.error("Failed to create event tap. Please grant Accessibility permission.")
        logger.error("Go to System Settings → Privacy & Security → Accessibility")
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

    // Setup HID manager for gesture button detection
    setupHIDManager()

    logger.info("MouseScopeAgent started successfully. Listening for mouse events...")

    // Run the event loop
    CFRunLoopRun()
}

// Start the agent
main()
