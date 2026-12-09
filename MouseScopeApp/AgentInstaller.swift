//
//  AgentInstaller.swift
//  MouseScopeApp
//
//  Drives deployment of the host app into /Applications/, registration of the
//  MouseScopeAgent LaunchAgent via SMAppService, and a read-only system-status
//  diagnostic.
//

import Foundation
import CoreGraphics
import ApplicationServices
import ServiceManagement
import CryptoKit
import Observation
import OSLog

extension Logger {
    fileprivate nonisolated static let installer = Logger(subsystem: "com.adlerscope.mousescope.app", category: "Installer")
}

/// Read-only view of everything the System Status tab inspects. Gathered off the
/// main actor (`launchctl list` and hashing touch subprocesses and disk) and
/// handed back as one Sendable value so SwiftUI applies it in a single update.
struct SystemStatusSnapshot: Sendable, Equatable {
    let installedAppExists: Bool
    let installedAgentHash: String?
    let runningAgentHash: String?
    let agentRunning: Bool
    let staleJobs: [String]
    let inputMonitoringGranted: Bool
    let accessibilityGranted: Bool
    /// Seconds since the agent last refreshed its heartbeat, or `nil` if the
    /// heartbeat file is missing. A running agent with a stale/missing heartbeat
    /// is the "process alive, tap dead" state.
    let heartbeatAge: TimeInterval?
    /// Whether the agent reported its event tap as enabled in the last heartbeat.
    let tapEnabled: Bool
    /// Last mouse battery reading the agent published over HID++, or `nil` if none
    /// exists yet (agent not running, or mouse never seen).
    let mouseBattery: MouseBatteryStatus?
}

@MainActor
@Observable
final class AgentInstaller {
    enum InstallState: Equatable {
        case unknown
        case notInstalled(currentLocation: URL)
        case installedNotRegistered
        case installedRequiresApproval
        case installedEnabled
        case working(String)
        case failed(String)
    }

    nonisolated static let appBundleID = "com.adlerscope.mousescope.app"
    nonisolated static let agentLabel = "com.adlerscope.mousescope.agent"
    nonisolated static let agentPlistName = "com.adlerscope.mousescope.agent.plist"
    nonisolated static let agentExecutableName = "MouseScopeAgent"
    nonisolated static let targetURL = URL(fileURLWithPath: "/Applications/MouseScopeApp.app")

    /// Shared heartbeat file the agent publishes (see `MouseScopeAgent/main.swift`).
    /// Neither target is sandboxed, so both resolve this to the same user path.
    nonisolated static let heartbeatURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MouseScope/agent-heartbeat")

    /// A heartbeat older than this means the agent's run loop/tap is not healthy.
    /// The agent refreshes every 5 s, so this tolerates a couple of missed beats.
    nonisolated static let heartbeatStaleThreshold: TimeInterval = 15

    private let agentService = SMAppService.agent(plistName: AgentInstaller.agentPlistName)

    private(set) var state: InstallState = .unknown
    private(set) var agentStatus: SMAppService.Status = .notRegistered

    /// Guards the heartbeat-based auto-restart against tight loops: we re-heal at
    /// most once per this interval (a fresh agent needs a moment to start beating).
    private var lastAutoHeal: Date?

    var isRunningFromApplications: Bool {
        Bundle.main.bundleURL.standardizedFileURL == Self.targetURL.standardizedFileURL
    }

    var isAgentEnabled: Bool { agentStatus == .enabled }

    var agentStatusDescription: String {
        switch agentStatus {
        case .notRegistered:    "Not registered"
        case .enabled:          "Enabled"
        case .requiresApproval: "Requires approval"
        case .notFound:         "Not found"
        @unknown default:       "Unknown"
        }
    }

    // MARK: - State

    func refresh() {
        agentStatus = agentService.status
        state = currentState()
    }

    private func currentState() -> InstallState {
        guard isRunningFromApplications else {
            return .notInstalled(currentLocation: Bundle.main.bundleURL.standardizedFileURL)
        }
        switch agentStatus {
        case .enabled:          return .installedEnabled
        case .requiresApproval: return .installedRequiresApproval
        default:                return .installedNotRegistered
        }
    }

    // MARK: - Install / Relaunch

    /// Copy this build into `/Applications/`, then spawn the installed copy and
    /// exit. Registration is deferred to the relaunched instance: SMAppService
    /// registers the plist of the *current* bundle, so registering from the
    /// volatile DerivedData copy would bind the wrong path.
    func installAndRelaunch() {
        state = .working("Copying to /Applications/")
        do {
            try copyToApplications()
        } catch {
            Logger.installer.error("Copy failed: \(error.localizedDescription, privacy: .public)")
            state = .failed("Copy to /Applications/ failed: \(error.localizedDescription)")
            return
        }
        relaunchFromApplications()
    }

    func enable() {
        state = .working("Registering agent")
        do {
            try agentService.register()
            Logger.installer.info("Agent registered")
        } catch {
            Logger.installer.error("Register failed: \(error.localizedDescription, privacy: .public)")
            state = .failed("Enable failed: \(error.localizedDescription)")
            return
        }
        refresh()
        // Registration may have launched the agent before its permissions took
        // effect; force a clean restart so the tap is created under current TCC.
        Task { await restartAgent() }
    }

    func disable() {
        state = .working("Unregistering agent")
        do {
            try agentService.unregister()
            Logger.installer.info("Agent unregistered")
        } catch {
            Logger.installer.error("Unregister failed: \(error.localizedDescription, privacy: .public)")
            state = .failed("Disable failed: \(error.localizedDescription)")
            return
        }
        refresh()
    }

    /// Spawn the `/Applications/` copy via LaunchServices, then exit. `open` is a
    /// short-lived binary that hands off to launchd, so exiting right after is safe.
    private func relaunchFromApplications() {
        do {
            try Self.runChecking("/usr/bin/open", arguments: ["-n", Self.targetURL.path])
            Logger.installer.info("Relaunching from \(Self.targetURL.path, privacy: .public)")
            exit(0)
        } catch {
            Logger.installer.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
            state = .failed("Relaunch failed: \(error.localizedDescription)")
        }
    }

    private func copyToApplications() throws {
        let source = Bundle.main.bundleURL
        let target = Self.targetURL
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: source, to: target)
        Logger.installer.info("Copied bundle to \(target.path, privacy: .public)")
    }

    // MARK: - System status

    /// Build the snapshot on a detached task: `launchctl list` and hashing the
    /// agent executable are slow enough to stutter the UI on the main actor.
    func gatherSystemStatusSnapshot() async -> SystemStatusSnapshot {
        let runningBundle = Bundle.main.bundleURL
        return await Task.detached(priority: .userInitiated) {
            let exists = FileManager.default.fileExists(atPath: Self.targetURL.path)
            let installedHash = Self.agentExecutableHash(forAppBundle: Self.targetURL)
            let runningHash = Self.agentExecutableHash(forAppBundle: runningBundle)
            let entries = Self.launchctlEntries()
            let agentRunning = entries.contains { $0.label == Self.agentLabel && $0.running }
            let stale = Self.staleAgentLabels(from: entries)
            let heartbeat = Self.readHeartbeat()
            return SystemStatusSnapshot(
                installedAppExists: exists,
                installedAgentHash: installedHash,
                runningAgentHash: runningHash,
                agentRunning: agentRunning,
                staleJobs: stale,
                inputMonitoringGranted: CGPreflightListenEventAccess(),
                accessibilityGranted: AXIsProcessTrusted(),
                heartbeatAge: heartbeat.age,
                tapEnabled: heartbeat.tapEnabled,
                mouseBattery: MouseBatteryStatus.load()
            )
        }.value
    }

    /// If launchd has an agent process for the current build but its tap heartbeat
    /// is stale or missing ("running, tap dead"), restart it once so the tap is
    /// recreated under the current TCC grants. Returns a fresh snapshot if it
    /// restarted, else `nil`. Only heals the deployed build (hashes match), so it
    /// never pointlessly bounces an out-of-date agent.
    func autoHealIfNeeded(_ snapshot: SystemStatusSnapshot) async -> SystemStatusSnapshot? {
        guard snapshot.agentRunning,
              let installed = snapshot.installedAgentHash,
              installed == snapshot.runningAgentHash else { return nil }
        let isStale = snapshot.heartbeatAge.map { $0 > Self.heartbeatStaleThreshold } ?? true
        guard isStale else { return nil }
        if let last = lastAutoHeal, Date().timeIntervalSince(last) < 30 { return nil }
        lastAutoHeal = Date()
        Logger.installer.warning("Agent running but tap heartbeat stale — auto-restarting agent")
        await restartAgent()
        try? await Task.sleep(for: .seconds(2))
        return await gatherSystemStatusSnapshot()
    }

    /// Force a clean agent process via `launchctl kickstart -k`. The tap is only
    /// (re)created on a fresh start, and macOS applies TCC grants made while the
    /// process was already running only after such a restart.
    func restartAgent() async {
        await Task.detached(priority: .userInitiated) {
            do {
                try Self.runChecking("/bin/launchctl", arguments: ["kickstart", "-k", "gui/\(getuid())/\(Self.agentLabel)"])
                Logger.installer.info("Kickstarted agent")
            } catch {
                Logger.installer.error("Kickstart failed: \(error.localizedDescription, privacy: .public)")
            }
        }.value
    }

    /// Read and parse the agent heartbeat file: line 1 epoch seconds, line 2
    /// `1`/`0` tap-enabled. Returns `(nil, false)` when absent or unparseable.
    nonisolated static func readHeartbeat() -> (age: TimeInterval?, tapEnabled: Bool) {
        guard let text = try? String(contentsOf: heartbeatURL, encoding: .utf8) else {
            return (nil, false)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first,
              let timestamp = TimeInterval(first.trimmingCharacters(in: .whitespaces)) else {
            return (nil, false)
        }
        let age = Date().timeIntervalSince1970 - timestamp
        let enabled = lines.count > 1 && lines[1].trimmingCharacters(in: .whitespaces) == "1"
        return (age, enabled)
    }

    /// Boot out every launchd job that looks like one of ours but is not the
    /// canonical agent label — e.g. a stale `com.adlerscope.agent` left behind by
    /// an earlier bundle ID. Such a zombie keeps running old code and was the
    /// cause of the input freeze after the rename.
    func cleanupStaleJobs() async {
        let stale = await Task.detached(priority: .userInitiated) {
            Self.staleAgentLabels(from: Self.launchctlEntries())
        }.value

        await Task.detached(priority: .userInitiated) {
            let domain = "gui/\(getuid())"
            for label in stale {
                do {
                    try Self.runChecking("/bin/launchctl", arguments: ["bootout", "\(domain)/\(label)"])
                    Logger.installer.info("Booted out stale job \(label, privacy: .public)")
                } catch {
                    Logger.installer.error("Bootout failed for \(label, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }.value
    }

    // MARK: - Permissions

    func requestInputMonitoring() {
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openSettings(_ pane: SettingsPane) {
        _ = try? Self.runChecking("/usr/bin/open", arguments: [pane.urlString])
    }

    enum SettingsPane {
        case accessibility, inputMonitoring, loginItems

        /// The name System Settings shows for the pane on the running system.
        /// macOS 27 renamed the Accessibility privacy list.
        var title: String {
            switch self {
            case .accessibility:
                if #available(macOS 27, *) {
                    return "Device Control and Data Access"
                }
                return "Accessibility"
            case .inputMonitoring:
                return "Input Monitoring"
            case .loginItems:
                return "Login Items"
            }
        }

        var urlString: String {
            switch self {
            case .accessibility:   "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            case .inputMonitoring: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
            case .loginItems:      "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
            }
        }
    }

    // MARK: - Nonisolated helpers

    enum ProcessError: Error, LocalizedError {
        case nonZeroExit(executable: String, code: Int32, stderr: String)

        var errorDescription: String? {
            switch self {
            case let .nonZeroExit(executable, code, stderr):
                "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code \(code): \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            }
        }
    }

    /// One row of `launchctl list`: the job label and whether it currently has a PID.
    nonisolated static func launchctlEntries() -> [(label: String, running: Bool)] {
        let output = runCapturing("/bin/launchctl", arguments: ["list"])
        var result: [(String, Bool)] = []
        for line in output.split(separator: "\n").dropFirst() {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 3 else { continue }
            let pid = cols[0].trimmingCharacters(in: .whitespaces)
            let label = cols[2].trimmingCharacters(in: .whitespaces)
            result.append((label, Int(pid) != nil))
        }
        return result
    }

    /// Labels that belong to MouseScope but are not the canonical agent label.
    nonisolated static func staleAgentLabels(from entries: [(label: String, running: Bool)]) -> [String] {
        entries
            .map(\.label)
            .filter { label in
                let l = label.lowercased()
                return l.contains("adlerscope") && l.contains("agent") && label != agentLabel
            }
    }

    /// Hash the agent Mach-O inside an `.app` bundle. We hash the executable, not
    /// the whole bundle, so re-signing or `.DS_Store` drift cannot trip a false
    /// "out of date" verdict — the code itself is what matters.
    nonisolated static func agentExecutableHash(forAppBundle bundleURL: URL) -> String? {
        let executableURL = bundleURL
            .appendingPathComponent("Contents/MacOS")
            .appendingPathComponent(agentExecutableName)
        return hashFile(at: executableURL)
    }

    nonisolated static func hashFile(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func runChecking(_ executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        // Drain BEFORE waitUntilExit: pipes have a finite kernel buffer (~64 KB);
        // a chatty child that fills it would block on write and deadlock us.
        _ = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let stderr = String(decoding: stderrData, as: UTF8.self)
            throw ProcessError.nonZeroExit(executable: executable, code: process.terminationStatus, stderr: stderr)
        }
    }

    nonisolated static func runCapturing(_ executable: String, arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            Logger.installer.error("Failed to run \(executable, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return ""
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: stdoutData, as: UTF8.self)
    }
}
