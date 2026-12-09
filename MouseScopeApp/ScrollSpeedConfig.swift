//
//  ScrollSpeedConfig.swift
//  MouseScope
//
//  Shared between the host app (writer) and the agent (reader). Both targets
//  compile this file; it is the single source of truth for the scroll
//  settings wire format. Foundation-only so it links into the agent's command-line tool.
//

import Foundation

/// Signed per-wheel scroll multipliers, the Control-scroll zoom switch and the
/// gesture-button switch. A negative factor inverts that wheel's direction; the
/// magnitude scales its speed (1.0 = native). Persisted as JSON
/// in the Application Support directory both unsandboxed targets share — the same
/// channel the agent heartbeat uses.
///
/// Marked `nonisolated` so it stays isolation-agnostic: the app target compiles
/// with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (which would otherwise infer
/// the static members as `@MainActor`), while the agent target is nonisolated.
/// This is pure `Sendable` data and must read identically from both.
nonisolated struct ScrollSpeedConfig: Codable, Sendable, Equatable {
    /// Vertical main wheel (scroll Axis1). Default `1.0` = native, untouched.
    var verticalFactor: Double
    /// Horizontal thumb wheel (scroll Axis2). Default `1.0` = native, untouched.
    var horizontalFactor: Double
    /// When true, Control + the vertical mouse wheel is turned into a trackpad
    /// pinch (magnify gesture) for the window under the pointer instead of
    /// scrolling.
    var ctrlScrollZoom: Bool
    /// When true, the gesture button (which the mouse reports as Cmd+Tab) sends
    /// Cmd+Q to the front app instead. Off unless the file says otherwise.
    var gestureButtonQuitsApp: Bool

    /// Behaviour on a fresh install (no config file yet).
    static let `default` = ScrollSpeedConfig(
        verticalFactor: 1.0, horizontalFactor: 1.0, ctrlScrollZoom: true, gestureButtonQuitsApp: false
    )

    init(verticalFactor: Double, horizontalFactor: Double, ctrlScrollZoom: Bool, gestureButtonQuitsApp: Bool) {
        self.verticalFactor = verticalFactor
        self.horizontalFactor = horizontalFactor
        self.ctrlScrollZoom = ctrlScrollZoom
        self.gestureButtonQuitsApp = gestureButtonQuitsApp
    }

    private enum CodingKeys: String, CodingKey {
        case verticalFactor, horizontalFactor, ctrlScrollZoom, gestureButtonQuitsApp
    }

    /// Keys missing from an older config file fall back to ``default``, so adding
    /// a setting never discards the ones already stored.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = Self.default
        verticalFactor = try container.decodeIfPresent(Double.self, forKey: .verticalFactor) ?? fallback.verticalFactor
        horizontalFactor = try container.decodeIfPresent(Double.self, forKey: .horizontalFactor) ?? fallback.horizontalFactor
        ctrlScrollZoom = try container.decodeIfPresent(Bool.self, forKey: .ctrlScrollZoom) ?? fallback.ctrlScrollZoom
        gestureButtonQuitsApp = try container.decodeIfPresent(Bool.self, forKey: .gestureButtonQuitsApp) ?? fallback.gestureButtonQuitsApp
    }

    /// `~/Library/Application Support/MouseScope/scroll-config.json`. Resolves to
    /// the same path in both targets because neither is sandboxed.
    static var fileURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MouseScope/scroll-config.json")
    }

    /// Reads the persisted config, falling back to ``default`` on any error
    /// (missing file, partial write, decode failure) — graceful degradation, so
    /// the agent never loses its scroll handling over a bad read.
    static func load() -> ScrollSpeedConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let config = try? JSONDecoder().decode(ScrollSpeedConfig.self, from: data)
        else { return .default }
        return config
    }

    /// Atomically writes the config, creating the directory if needed.
    func save() throws {
        let dir = Self.fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: Self.fileURL, options: .atomic)
    }
}
