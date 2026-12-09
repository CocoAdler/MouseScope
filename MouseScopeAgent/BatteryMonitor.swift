//
//  BatteryMonitor.swift
//  MouseScopeAgent
//
//  Reads the MX Master 3 battery over Logitech HID++ 2.0 and publishes it to the
//  shared `MouseBatteryStatus` file for the host app to display. macOS exposes no
//  battery for this BLE mouse via IOKit, so HID++ (feature 0x1000) is the only
//  source. Requires Input Monitoring to receive the HID++ response reports — the
//  agent already holds it for the event tap.
//
//  All state here is touched only on the agent's run loop (the HID callbacks and
//  the poll timer all fire there), so the globals need no locking — same model as
//  the gesture HID manager and the heartbeat in main.swift.
//

import Foundation
import IOKit
import IOKit.hid
import os

private let batteryLogger = Logger(subsystem: "com.adlerscope.mousescope.agent", category: "Battery")

// MX Master 3 over Bluetooth LE: Logitech VID 0x046D, PID 0xB023. Also used by
// the gesture-button HID manager in main.swift.
let kMouseVID = 0x046D
let kMousePID = 0xB023

// HID++ 2.0 framing.
private let kHIDPPLong: UInt8 = 0x11        // long report id
private let kDeviceIndex: UInt8 = 0xFF      // direct (BT/USB) connection
private let kSwRoot: UInt8 = 0x1            // software id correlating the root query
private let kSwQuery: UInt8 = 0x9           // software id correlating the battery query
private let kFeatureBatteryStatus: UInt16 = 0x1000  // BatteryLevelStatus

// Battery changes slowly; a 5-minute poll keeps overhead negligible. The mouse is
// also queried immediately on (re)connect via the device-matched callback.
private let kBatteryPollInterval: CFTimeInterval = 300

private var batteryManager: IOHIDManager?
private var batteryDevice: IOHIDDevice?
private var batteryFeatureIndex: UInt8 = 0  // resolved 0x1000 index for this connection
private let batteryInputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)

/// Send a HID++ long request. hidapi convention on macOS: the report id is byte 0
/// of the buffer (omitting it makes SetReport succeed but the device never replies).
private func sendHIDPP(_ device: IOHIDDevice, featureIndex: UInt8, funcSw: UInt8, _ params: [UInt8]) {
    var report = [UInt8](repeating: 0, count: 20)
    report[0] = kHIDPPLong
    report[1] = kDeviceIndex
    report[2] = featureIndex
    report[3] = funcSw
    for (i, b) in params.enumerated() where i + 4 < 20 { report[i + 4] = b }
    let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(kHIDPPLong), report, report.count)
    if r != kIOReturnSuccess {
        batteryLogger.error("HID++ SetReport failed: \(String(format: "0x%08X", UInt32(bitPattern: r)), privacy: .public)")
    }
}

/// Query the battery. If the 0x1000 feature index is not yet resolved for this
/// connection, resolve it first; the root response chains into the battery query.
private func requestBattery(_ device: IOHIDDevice) {
    if batteryFeatureIndex != 0 {
        sendHIDPP(device, featureIndex: batteryFeatureIndex, funcSw: (0 << 4) | kSwQuery, [])
    } else {
        sendHIDPP(device, featureIndex: 0x00, funcSw: (0 << 4) | kSwRoot,
                  [UInt8(kFeatureBatteryStatus >> 8), UInt8(kFeatureBatteryStatus & 0xFF), 0x00])
    }
}

private let batteryInputCallback: IOHIDReportCallback = { _, result, _, _, _, report, reportLength in
    guard result == kIOReturnSuccess, reportLength >= 7 else { return }
    // The input buffer includes the report id as byte 0; the mouse's own input
    // reports (movement, id 0x02) arrive here too and are cheaply ignored.
    guard report[0] == kHIDPPLong else { return }

    let featIdx = report[2]
    let funcSw = report[3]
    let fn = funcSw >> 4
    let sw = funcSw & 0x0F

    // Root getFeature(0x1000) response → resolve the feature index, then query.
    if featIdx == 0x00 && fn == 0 && sw == kSwRoot {
        batteryFeatureIndex = report[4]
        if batteryFeatureIndex == 0 {
            batteryLogger.error("Mouse does not expose HID++ feature 0x1000 (battery)")
            return
        }
        if let device = batteryDevice {
            sendHIDPP(device, featureIndex: batteryFeatureIndex, funcSw: (0 << 4) | kSwQuery, [])
        }
        return
    }

    // BatteryLevelStatus response → publish for the host app.
    if featIdx != 0x00 && featIdx == batteryFeatureIndex && sw == kSwQuery {
        let level = Int(report[4])
        let next = Int(report[5])
        let charge = MouseBatteryStatus.Charge(rawValue: Int(report[6])) ?? .unknown
        let status = MouseBatteryStatus(level: level, nextLevel: next, charge: charge,
                                        timestamp: Date().timeIntervalSince1970)
        do {
            try status.save()
            batteryLogger.info("Mouse battery: \(level)% (next \(next)%, charge byte \(report[6]))")
        } catch {
            batteryLogger.error("Failed to publish mouse battery: \(error.localizedDescription, privacy: .public)")
        }
    }
}

private let batteryDeviceMatched: IOHIDDeviceCallback = { _, _, _, device in
    batteryLogger.info("MX Master 3 connected; querying battery")
    batteryDevice = device
    batteryFeatureIndex = 0  // re-resolve per connection
    IOHIDDeviceRegisterInputReportCallback(device, batteryInputBuffer, 64, batteryInputCallback, nil)
    IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))  // non-seizing: pointer keeps working
    requestBattery(device)
}

private let batteryDeviceRemoved: IOHIDDeviceCallback = { _, _, _, _ in
    batteryLogger.info("MX Master 3 disconnected")
    batteryDevice = nil
    batteryFeatureIndex = 0
}

private func batteryPollCallback(_ timer: CFRunLoopTimer?, _ info: UnsafeMutableRawPointer?) {
    if let device = batteryDevice { requestBattery(device) }
}

/// Start monitoring the mouse battery on the current run loop. Call once from main().
func setupBatteryMonitor() {
    batteryLogger.info("Setting up mouse battery monitor (HID++)…")
    let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    batteryManager = mgr

    let match: [String: Any] = [kIOHIDVendorIDKey as String: kMouseVID, kIOHIDProductIDKey as String: kMousePID]
    IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
    IOHIDManagerRegisterDeviceMatchingCallback(mgr, batteryDeviceMatched, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(mgr, batteryDeviceRemoved, nil)
    IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

    let r = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
    if r != kIOReturnSuccess {
        batteryLogger.error("Battery IOHIDManagerOpen failed: \(String(format: "0x%08X", UInt32(bitPattern: r)), privacy: .public)")
    }

    let timer = CFRunLoopTimerCreate(kCFAllocatorDefault,
                                     CFAbsoluteTimeGetCurrent() + kBatteryPollInterval,
                                     kBatteryPollInterval, 0, 0, batteryPollCallback, nil)
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
}
