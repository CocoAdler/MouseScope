//
//  MouseBatteryStatus.swift
//  MouseScope
//
//  Shared between the agent (writer) and the host app (reader). The agent reads
//  the mouse battery over Logitech HID++ and publishes it here; the System Status
//  tab displays it. Same file-based, unsandboxed channel as the heartbeat.
//
//  `nonisolated` for the same reason as ScrollSpeedConfig: the app target compiles
//  MainActor-isolated by default, the agent does not — this pure Sendable data
//  must read identically from both.
//

import Foundation

nonisolated struct MouseBatteryStatus: Codable, Sendable, Equatable {
    /// Charging state from HID++ 0x1000 (BatteryLevelStatus). Values out of this
    /// range are normalised to `.unknown` before persisting, so decoding never fails.
    enum Charge: Int, Codable, Sendable {
        case discharging = 0
        case recharging = 1
        case almostFull = 2
        case full = 3          // fully charged
        case slowRecharge = 4
        case unknown = 255
    }

    /// Coarse battery level the device reports (0–100, in discrete steps). While
    /// charging the MX Master 3 reports 0 here and conveys the real state via
    /// `charge` instead — so `0` + `recharging` means "charging", not "empty".
    var level: Int
    /// The next lower discrete level the device will report (HID++ 0x1000).
    var nextLevel: Int
    var charge: Charge
    /// Epoch seconds when the agent obtained this reading (for staleness checks).
    var timestamp: Double

    var isCharging: Bool { charge == .recharging || charge == .slowRecharge }
    var ageSeconds: TimeInterval { Date().timeIntervalSince1970 - timestamp }

    /// `~/Library/Application Support/MouseScope/mouse-battery.json`. Same path in
    /// both targets since neither is sandboxed.
    static var fileURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MouseScope/mouse-battery.json")
    }

    /// Returns the last published reading, or `nil` if none exists yet or it is
    /// unreadable — "no reading" is a real state the UI shows as unknown.
    static func load() -> MouseBatteryStatus? {
        guard let data = try? Data(contentsOf: fileURL),
              let status = try? JSONDecoder().decode(MouseBatteryStatus.self, from: data)
        else { return nil }
        return status
    }

    /// Atomically writes the reading, creating the directory if needed.
    func save() throws {
        let dir = Self.fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: Self.fileURL, options: .atomic)
    }
}
