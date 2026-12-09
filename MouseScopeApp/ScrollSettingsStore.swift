//
//  ScrollSettingsStore.swift
//  MouseScopeApp
//
//  Owns the editable settings for the Settings tab (wheel speed and inversion,
//  Control-scroll zoom, gesture button) and persists them to the shared config file
//  the agent polls. Presents the signed wire-format
//  factor as two intuitive controls per wheel — a magnitude (speed) and an invert
//  toggle — while keeping ``ScrollSpeedConfig`` as the single source of truth.
//

import Foundation
import Observation
import OSLog

extension Logger {
    fileprivate nonisolated static let scrollSettings = Logger(subsystem: "com.adlerscope.mousescope.app", category: "ScrollSettings")
}

@MainActor
@Observable
final class ScrollSettingsStore {
    /// Bounds for the speed sliders. The minimum stays above zero so a magnitude
    /// of 0 can never erase the sign (inversion) carried by the signed factor.
    static let minSpeed = 0.25
    static let maxSpeed = 5.0

    private(set) var config: ScrollSpeedConfig

    /// When false, edits update the in-memory config but are not written to disk.
    /// Used by previews so rendering and interaction never touch the filesystem.
    private let persists: Bool

    init(config: ScrollSpeedConfig = .default, persists: Bool = true) {
        self.config = config
        self.persists = persists
    }

    /// Load the persisted config from disk. Kept separate from `init` so previews
    /// can construct a store without a filesystem read.
    static func loadFromDisk() -> ScrollSettingsStore {
        ScrollSettingsStore(config: .load(), persists: true)
    }

    // MARK: - Per-wheel bindings (magnitude + inversion ↔ signed factor)

    var verticalSpeed: Double {
        get { abs(config.verticalFactor) }
        set {
            config.verticalFactor = Self.signed(magnitude: newValue, inverted: config.verticalFactor < 0)
            persist()
        }
    }

    var verticalInverted: Bool {
        get { config.verticalFactor < 0 }
        set {
            config.verticalFactor = Self.signed(magnitude: abs(config.verticalFactor), inverted: newValue)
            persist()
        }
    }

    var horizontalSpeed: Double {
        get { abs(config.horizontalFactor) }
        set {
            config.horizontalFactor = Self.signed(magnitude: newValue, inverted: config.horizontalFactor < 0)
            persist()
        }
    }

    var horizontalInverted: Bool {
        get { config.horizontalFactor < 0 }
        set {
            config.horizontalFactor = Self.signed(magnitude: abs(config.horizontalFactor), inverted: newValue)
            persist()
        }
    }

    // MARK: - Control-scroll zoom

    var ctrlScrollZoom: Bool {
        get { config.ctrlScrollZoom }
        set {
            config.ctrlScrollZoom = newValue
            persist()
        }
    }

    // MARK: - Gesture button

    var gestureButtonQuitsApp: Bool {
        get { config.gestureButtonQuitsApp }
        set {
            config.gestureButtonQuitsApp = newValue
            persist()
        }
    }

    // MARK: - Helpers

    /// Combine a UI magnitude (clamped to the slider range) and an invert flag
    /// into the signed factor stored on disk and read by the agent.
    private static func signed(magnitude: Double, inverted: Bool) -> Double {
        let clamped = min(max(magnitude, minSpeed), maxSpeed)
        return inverted ? -clamped : clamped
    }

    private func persist() {
        guard persists else { return }
        do {
            try config.save()
        } catch {
            Logger.scrollSettings.error("Failed to save scroll config: \(error.localizedDescription, privacy: .public)")
        }
    }
}
