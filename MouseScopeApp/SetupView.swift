//
//  SetupView.swift
//  MouseScopeApp
//
//  Deploy-and-enable tab. Drives the AgentInstaller through install-to-
//  /Applications, relaunch, and SMAppService register/unregister.
//

import SwiftUI

struct SetupView: View {
    let installer: AgentInstaller

    var body: some View {
        VStack(spacing: 20) {
            header
            statusCard
            actionRow
            footer
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 48, weight: .regular))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text("MouseScope")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Mouse Button Remapper")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                statusIcon
                Text(statusTitle).font(.headline)
            }
            Text(statusDetail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch installer.state {
        case .installedEnabled:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .installedRequiresApproval:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .installedNotRegistered, .notInstalled:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .working:
            ProgressView().controlSize(.small)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .unknown:
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        }
    }

    private var statusTitle: String {
        switch installer.state {
        case .installedEnabled:          "Active"
        case .installedRequiresApproval: "Requires approval"
        case .installedNotRegistered:    "Installed but disabled"
        case .notInstalled:              "Not installed"
        case .working(let label):        label
        case .failed:                    "Setup failed"
        case .unknown:                   "Checking…"
        }
    }

    private var statusDetail: String {
        switch installer.state {
        case .installedEnabled:
            "The agent is registered and runs in the background. Grant Input Monitoring and \(AgentInstaller.SettingsPane.accessibility.title) (System Status tab) for the remapping to work."
        case .installedRequiresApproval:
            "Registered, but macOS needs your approval. Open Login Items and enable MouseScopeApp under “Allow in the Background”."
        case .installedNotRegistered:
            "The app lives in /Applications/ but the agent is not registered. Click Enable."
        case let .notInstalled(currentLocation):
            "Running from \(currentLocation.path). Click Install & Relaunch to deploy this build to /Applications/ and reopen from there (required for a stable, signed LaunchAgent)."
        case .working(let label):
            "\(label)…"
        case .failed(let reason):
            reason
        case .unknown:
            "Determining current install state…"
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            primaryButton
            Button("Refresh") { installer.refresh() }
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch installer.state {
        case .notInstalled, .failed:
            Button("Install & Relaunch") { installer.installAndRelaunch() }
                .buttonStyle(.borderedProminent)
        case .installedNotRegistered:
            Button("Enable") { installer.enable() }
                .buttonStyle(.borderedProminent)
        case .installedRequiresApproval:
            Button("Open Login Items") { installer.openSettings(.loginItems) }
                .buttonStyle(.borderedProminent)
        case .installedEnabled:
            Button("Disable") { installer.disable() }
                .buttonStyle(.bordered)
        case .working, .unknown:
            Button("Working…") {}
                .disabled(true)
        }
    }

    private var footer: some View {
        Text("Middle = Screenshot · Back = Copy · Forward = Paste · Gesture = Quit (if on in Settings)")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
    }
}

#Preview("Not installed") {
    let installer = AgentInstaller()
    return SetupView(installer: installer)
}

#Preview("Active") {
    SetupView(installer: AgentInstaller())
}
