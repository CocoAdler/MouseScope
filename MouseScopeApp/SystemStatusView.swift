//
//  SystemStatusView.swift
//  MouseScopeApp
//
//  Read-only diagnostics: /Applications presence, agent executable hash
//  (installed vs running), SMAppService registration, whether the agent is
//  actually running, stale launchctl jobs, and the two TCC permissions the
//  event tap needs. Status gathering runs on a background task.
//

import SwiftUI

struct SystemStatusView: View {
    let installer: AgentInstaller

    @State private var snapshot: SystemStatusSnapshot?
    @State private var lastRefresh = Date()
    @State private var isRefreshing = false
    @State private var isWorking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("System Status").font(.title2.weight(.semibold))
                    Spacer()
                    Button {
                        Task { await refresh() }
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRefreshing)
                }

                statusRow(
                    title: "/Applications/ bundle",
                    value: snapshot.map { $0.installedAppExists ? "Present" : "Missing" } ?? "Checking…",
                    tone: tone(snapshot?.installedAppExists),
                    detail: "Expected at \(AgentInstaller.targetURL.path). Use the Setup tab to deploy."
                )

                statusRow(
                    title: "Agent executable hash",
                    value: hashValue,
                    tone: hashTone,
                    detail: hashDetail
                )

                statusRow(
                    title: "Agent registration",
                    value: installer.agentStatusDescription,
                    tone: installer.isAgentEnabled ? .ok : .warn,
                    detail: "SMAppService registration state for \(AgentInstaller.agentLabel)."
                )

                statusRow(
                    title: "Event tap",
                    value: tapValue,
                    tone: tapTone,
                    detail: tapDetail
                )

                statusRow(
                    title: "Agent running",
                    value: snapshot.map { $0.agentRunning ? "Running" : "Stopped" } ?? "Checking…",
                    tone: tone(snapshot?.agentRunning),
                    detail: "Whether launchd has a process for the agent label — process presence only. See Event tap for whether it actually works."
                )

                statusRow(
                    title: "launchctl jobs",
                    value: jobsValue,
                    tone: tone(snapshot.map { $0.staleJobs.isEmpty }),
                    detail: jobsDetail
                )

                statusRow(
                    title: "Input Monitoring",
                    value: snapshot.map { $0.inputMonitoringGranted ? "Granted" : "Not granted" } ?? "Checking…",
                    tone: tone(snapshot?.inputMonitoringGranted),
                    detail: "Required by the event tap. Without it the tap times out and freezes input."
                )

                statusRow(
                    title: AgentInstaller.SettingsPane.accessibility.title,
                    value: snapshot.map { $0.accessibilityGranted ? "Granted" : "Not granted" } ?? "Checking…",
                    tone: tone(snapshot?.accessibilityGranted),
                    detail: "Required to modify and post events (button remapping, scroll speed/inversion)."
                )

                statusRow(
                    title: "Mouse battery",
                    value: batteryValue,
                    tone: batteryTone,
                    detail: batteryDetail
                )

                actions

                Text("Last refresh: \(lastRefresh.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task { await refresh() }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 12) {
            if let snapshot,
               snapshot.installedAppExists,
               snapshot.runningAgentHash != nil,
               snapshot.installedAgentHash != snapshot.runningAgentHash {
                Button("Sync to /Applications/") {
                    isWorking = true
                    installer.installAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)
            }

            if let snapshot, snapshot.agentRunning {
                if tapHealthy(snapshot) {
                    Button("Restart agent") { triggerRestart() }
                        .buttonStyle(.bordered)
                        .disabled(isWorking)
                } else {
                    Button("Restart agent") { triggerRestart() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isWorking)
                }
            }

            if let snapshot, !snapshot.staleJobs.isEmpty {
                Button("Clean up stale jobs") {
                    Task {
                        isWorking = true
                        await installer.cleanupStaleJobs()
                        await refresh()
                        isWorking = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking)
            }

            if let snapshot, !snapshot.inputMonitoringGranted {
                Button("Input Monitoring…") { installer.openSettings(.inputMonitoring) }
                    .buttonStyle(.bordered)
            }

            if let snapshot, !snapshot.accessibilityGranted {
                Button("\(AgentInstaller.SettingsPane.accessibility.title)…") { installer.openSettings(.accessibility) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func tapHealthy(_ s: SystemStatusSnapshot) -> Bool {
        guard let age = s.heartbeatAge, age <= AgentInstaller.heartbeatStaleThreshold else { return false }
        return s.tapEnabled
    }

    private var tapValue: String {
        guard let snapshot else { return "Checking…" }
        return tapHealthy(snapshot) ? "Active" : "Not responding"
    }

    private var tapTone: Tone {
        guard let snapshot else { return .neutral }
        return tapHealthy(snapshot) ? .ok : .warn
    }

    private var tapDetail: String {
        guard let snapshot else { return "Reading the agent heartbeat…" }
        if tapHealthy(snapshot) {
            return "The agent's event tap is live and refreshing its heartbeat — remapping is working."
        }
        if snapshot.heartbeatAge == nil {
            return "No heartbeat from the agent. The process may be running with a dead tap (e.g. permissions granted after launch). Restart the agent."
        }
        return "Heartbeat is stale (tap not refreshing or disabled). Restart the agent to recreate the tap under current permissions."
    }

    private var hashValue: String {
        guard let snapshot else { return "Checking…" }
        guard let installed = snapshot.installedAgentHash else { return "—" }
        guard let running = snapshot.runningAgentHash else { return "Running build unavailable" }
        return installed == running ? "In sync" : "Out of date"
    }

    private var hashTone: Tone {
        guard let snapshot, let i = snapshot.installedAgentHash, let r = snapshot.runningAgentHash else { return .neutral }
        return i == r ? .ok : .warn
    }

    private var hashDetail: String {
        guard let snapshot else { return "Computing SHA-256 of the installed and running agent…" }
        guard let installed = snapshot.installedAgentHash else { return "No installed agent to compare against." }
        guard let running = snapshot.runningAgentHash else { return "Could not read the running build's agent." }
        let p = { (s: String) in s.prefix(12) }
        return installed == running
            ? "SHA-256 \(p(installed))… matches the running build."
            : "Installed \(p(installed))…  ≠  Running \(p(running))… — use Sync."
    }

    /// The agent polls every 5 min; a reading older than this means it stopped
    /// updating (agent down, or mouse asleep/disconnected).
    private let batteryStaleThreshold: TimeInterval = 20 * 60

    private var batteryValue: String {
        guard let snapshot else { return "Checking…" }
        guard let b = snapshot.mouseBattery else { return "Unknown" }
        if b.ageSeconds > batteryStaleThreshold { return "Unknown (stale)" }
        switch b.charge {
        case .full:                    return "Full"
        case .almostFull:              return "Charging (almost full)"
        case .recharging, .slowRecharge: return b.level > 0 ? "Charging (\(b.level)%)" : "Charging"
        case .discharging, .unknown:   return "\(b.level)%"
        }
    }

    private var batteryTone: Tone {
        guard let snapshot, let b = snapshot.mouseBattery, b.ageSeconds <= batteryStaleThreshold else { return .neutral }
        if b.isCharging || b.charge == .full || b.charge == .almostFull { return .ok }
        return b.level <= 10 ? .warn : .ok
    }

    private var batteryDetail: String {
        guard let snapshot else { return "Reading the mouse battery…" }
        guard let b = snapshot.mouseBattery else {
            return "No reading yet. The agent reads the MX Master 3 battery over HID++ — needs a running agent with Input Monitoring."
        }
        if b.ageSeconds > batteryStaleThreshold {
            return "Last reading \(Self.ageText(b.ageSeconds)) ago — the mouse may be asleep or disconnected."
        }
        if b.charge == .full { return "Mouse battery is full." }
        if b.isCharging || b.charge == .almostFull {
            return "Mouse is charging. The MX Master 3 does not report a precise level while charging."
        }
        return "Reported by the mouse in coarse steps over Bluetooth. A precise percentage is not available from this device."
    }

    private static func ageText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private var jobsValue: String {
        guard let snapshot else { return "Checking…" }
        let count = snapshot.staleJobs.count
        return count == 0 ? "Clean" : "\(count) stale"
    }

    private var jobsDetail: String {
        guard let snapshot else { return "Reading launchctl list on a background task…" }
        if snapshot.staleJobs.isEmpty {
            return "Only \(AgentInstaller.agentLabel) is registered."
        }
        return "Leftover jobs from a previous bundle ID keep running old code:\n\(snapshot.staleJobs.joined(separator: "\n"))\n\nClean up to boot them out."
    }

    private func triggerRestart() {
        Task {
            isWorking = true
            await installer.restartAgent()
            try? await Task.sleep(for: .seconds(2))
            await refresh()
        }
    }

    private func refresh() async {
        isRefreshing = true
        installer.refresh()
        let gathered = await installer.gatherSystemStatusSnapshot()
        // "Running but tap dead" self-heals here: a stale heartbeat triggers one
        // guarded agent restart, and we show the post-restart snapshot.
        snapshot = await installer.autoHealIfNeeded(gathered) ?? gathered
        lastRefresh = Date()
        isRefreshing = false
        isWorking = false
    }

    private func tone(_ ok: Bool?) -> Tone {
        guard let ok else { return .neutral }
        return ok ? .ok : .warn
    }

    private enum Tone {
        case ok, warn, neutral

        var color: Color {
            switch self {
            case .ok:      .green
            case .warn:    .orange
            case .neutral: .secondary
            }
        }

        var symbol: String {
            switch self {
            case .ok:      "checkmark.circle.fill"
            case .warn:    "exclamationmark.triangle.fill"
            case .neutral: "minus.circle"
            }
        }
    }

    private func statusRow(title: String, value: String, tone: Tone, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tone.symbol)
                .foregroundStyle(tone.color)
                .imageScale(.large)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(value)
                        .font(.body.monospaced())
                        .foregroundStyle(tone.color)
                }
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#Preview {
    SystemStatusView(installer: AgentInstaller())
        .frame(width: 460, height: 560)
}
