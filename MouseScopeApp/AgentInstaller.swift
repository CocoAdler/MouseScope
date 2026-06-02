//
//  AgentInstaller.swift
//  MouseScopeApp
//
//  Drives deployment of the host app into /Applications/, registration of the
//  MouseScopeAgent LaunchAgent via SMAppService, and a read-only system-status
//  diagnostic. Modeled on MarkdownQuickLook's ExtensionInstaller, adapted from
//  the Quick Look extension world (pluginkit/lsregister) to the LaunchAgent
//  world (SMAppService/launchctl).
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

    private let agentService = SMAppService.agent(plistName: AgentInstaller.agentPlistName)

    private(set) var state: InstallState = .unknown
    private(set) var agentStatus: SMAppService.Status = .notRegistered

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
            return SystemStatusSnapshot(
                installedAppExists: exists,
                installedAgentHash: installedHash,
                runningAgentHash: runningHash,
                agentRunning: agentRunning,
                staleJobs: stale,
                inputMonitoringGranted: CGPreflightListenEventAccess(),
                accessibilityGranted: AXIsProcessTrusted()
            )
        }.value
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
