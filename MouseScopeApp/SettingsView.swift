//
//  SettingsView.swift
//  MouseScopeApp
//
//  Reference of the fixed button mappings and quick links to the permission
//  panes the agent depends on.
//

import SwiftUI

struct SettingsView: View {
    let installer: AgentInstaller

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Button Mappings").font(.title2.weight(.semibold))

            VStack(alignment: .leading, spacing: 4) {
                MappingRow(button: "Button 3 (Middle)", shortcut: "⌘⌃⇧4", action: "Screenshot")
                MappingRow(button: "Button 4 (Back)", shortcut: "⌘C", action: "Copy")
                MappingRow(button: "Button 5 (Forward)", shortcut: "⌘V", action: "Paste")
                MappingRow(button: "Gesture Button", shortcut: "⌘Q", action: "Quit App")
            }
            .font(.system(.callout, design: .monospaced))

            Text("Vertical scroll is inverted for the discrete mouse wheel only; the trackpad (incl. Continuity) is left untouched.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Permissions").font(.headline)
            HStack(spacing: 12) {
                Button("Accessibility")    { installer.openSettings(.accessibility) }
                Button("Input Monitoring") { installer.openSettings(.inputMonitoring) }
                Button("Login Items")      { installer.openSettings(.loginItems) }
            }
            .buttonStyle(.bordered)

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MappingRow: View {
    let button: String
    let shortcut: String
    let action: String

    var body: some View {
        HStack {
            Text(button).frame(width: 150, alignment: .leading)
            Text("→")
            Text(shortcut).foregroundStyle(.tint)
            Text("(\(action))").foregroundStyle(.secondary)
        }
    }
}

#Preview {
    SettingsView(installer: AgentInstaller())
        .frame(width: 460, height: 520)
}
